# zink: PBO texture uploads produce all-zero data in descriptor buffer mode

## Summary

With zink's descriptor buffer mode (`ZINK_DESCRIPTORS=db`, which `auto` selects
when the driver supports `VK_EXT_descriptor_buffer`), uploading a texture from a
PBO via `glTexSubImage2D` leaves the texture completely zeroed. No GL error is
reported and no Vulkan validation error is visible without validation layers.
The same upload works with `ZINK_DESCRIPTORS=lazy`, and on the native NVIDIA GL
driver.

This affects Mesa's `try_pbo_upload()` path (`st_cb_texture.c`), which builds a
`PIPE_BUFFER` sampler view (uniform texel buffer), renders a shader that does
`texelFetch(samplerBuffer, ...)` into the destination texture surface. On zink
in db mode the shader reads zeros, so the texture stays black.

## Environment

- Mesa: 26.3.2 (also reproducible on the same tree with no local patches)
- Driver: zink / Vulkan 1.4, NVIDIA RTX 5060 (NVIDIA proprietary, Windows)
- App: minimal Win32 + WGL test in C (GL 3.3), see below

## Reproducer

Minimal test (2D path, no game required):

```c
glGenTextures(1, &tex);
glBindTexture(GL_TEXTURE_2D, tex);
glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 64, 64, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);

glGenBuffers(1, &pbo);
glBindBuffer(GL_ARRAY_BUFFER, pbo);
glBufferData(GL_ARRAY_BUFFER, 64 * 64 * 4, orange_pixels, GL_STATIC_DRAW);

glBindBuffer(GL_PIXEL_UNPACK_BUFFER, pbo);
glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 64, 64, GL_RGBA, GL_UNSIGNED_BYTE, (const void *)0);
glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);

glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA, GL_UNSIGNED_BYTE, out);
// db:   out = 0,0,0,0        (expected 255,128,0,255)
// lazy: out = 255,128,0,255
```

`glGetError()` stays 0 in both cases. A cube-map variant (six faces uploaded
from one PBO at per-face offsets, then sampled with `samplerCube` and
`texture()`) shows the same: all six faces black in db mode, correct in lazy
mode. The game-visible symptom is any texture uploaded through this path
(e.g. Minecraft 26.3's panorama texture) being black.

## Suspected location

- `src/mesa/state_tracker/st_cb_texture.c: try_pbo_upload()` creates
  `PIPE_BUFFER` sampler views and renders into a texture surface.
- zink fills the db texel buffer descriptor in
  `src/gallium/drivers/zink/zink_context.c: update_descriptor_state_sampler()`:

```c
ctx->di.db.tbos[shader][slot].address = res->obj->bda + ctx->sampler_views[shader][slot]->u.buf.offset;
ctx->di.db.tbos[shader][slot].range = zink_sampler_view(...)->tbo_size;
ctx->di.db.tbos[shader][slot].format = zink_get_format(screen, ...->format);
```

and the descriptor template/db size are set up in `zink_descriptors.c`
(`init_db_template_entry()` case `VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER`), then
`vkGetDescriptorEXT` is called in the program descriptor update path
(`zink_descriptors.c:1225`).

Possible causes: `bda` being zero for buffers created before the db mode is
settled, `tbo_size`/`range` being zero, or the db descriptor data being
generated from a template offset that is not the texel buffer address info.

## Expected

`glTexSubImage2D` from a PBO works in db mode like it does in lazy mode.

## Additional evidence (added after instrumentation)

The failure only happens on the **shader object + descriptor buffer** combination:

| Configuration | 2D PBO upload | cube PBO upload |
|---|---|---|
| zink, `ZINK_DESCRIPTORS=db` (auto) | fails (readback 0) | fails (black) |
| zink, `ZINK_DESCRIPTORS=lazy` | works | works |
| zink, `ZINK_DESCRIPTORS=db` + `ZINK_DEBUG=noshobj` | works | works |
| NVIDIA native GL | works | works |

`ZINK_DEBUG=noshobj` disables `EXT_shader_object` (`zink_screen.c:3017-3019`), which
makes zink use the program-level descriptor path
(`zink_descriptors_update_masked_buffer()`) instead of the shader-object separable
path (`update_separable()`).

Instrumentation of the separable path shows the descriptor data itself is valid:

```
ZINK_DB_TBO bind: stage=4 slot=0 buf_size=16384 bda=0xcc40000 view_off=0 tbo_size=16384 range=16384
ZINK_DB_DESC precompile layout: binding=129 off=0 db_total=64 num=2
ZINK_DB_DESC separable: stage=4 i=1 layout_off=0 desc_off=0 tpl_off=82776 stride=40 db_size=16 ai_addr=0xcc40000 ai_range=16384 ai_fmt=37
ZINK_DB_DESC layout: type=1 i=0 binding=128 vktype=4 off=0 db_total=64
ZINK_DB_DESC bind: stage=4 set_idx=4 db_offset=0
```

Note the same texel buffer binding is `binding=129` in the precompile/separable
layout but `binding=128` in the program layout, and `vkCmdSetDescriptorBufferOffsetsEXT`
is called with `set_idx=4` while writing via the precompile offsets. This binding
number / offset mismatch is the prime suspect for the shader object path.

