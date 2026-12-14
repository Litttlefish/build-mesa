# zink: internal shader separable precompile + descriptor buffers yields zero texel buffer reads (PBO texture uploads broken)

## Summary

With zink on a driver that exposes `VK_EXT_shader_object` and with descriptor
buffer mode active (`ZINK_DESCRIPTORS=db`, the `auto` default there), uploading a
texture from a PBO (`glTexSubImage2D` with `GL_PIXEL_UNPACK_BUFFER`) silently
leaves the destination texture all zero. No GL error is raised, and Vulkan
validation (core + synchronization + GPU-AV) reports nothing.

The affected Mesa path is `st_TexSubImage()` -> `try_pbo_upload()` (used by
Minecraft 26.3 / RenderPearl `copyBufferToTexture`, and by any app that uploads
through a PBO).

Disabling the separable precompile of **internal** shaders fixes it:

```c
/* zink_program.c, gfx_shader_init_job() */
-   if (zs->info.separate_shader && zink_descriptor_mode == ZINK_DESCRIPTOR_MODE_DB &&
-       (screen->info.have_EXT_shader_object || ...)) {
+   if (zs->info.separate_shader && zink_descriptor_mode == ZINK_DESCRIPTOR_MODE_DB &&
+       !zs->info.internal &&
+       (screen->info.have_EXT_shader_object || ...)) {
```

## Environment

- Mesa 26.3.2 (also reproducible on the same tree with no local patches)
- Driver: zink / Vulkan 1.4, NVIDIA RTX 5060, NVIDIA proprietary driver, Windows 11
- Driver exposes `VK_EXT_shader_object`; `ZINK_DESCRIPTORS=db` is selected
  (either forced or via `auto`)

## Reproducer

Minimal 2D case (self-contained Win32 + WGL, GL 3.3):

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
// db:    out = 0,0,0,0        (expected 255,128,0,255)
// lazy:  out = 255,128,0,255
```

A cube-map variant (six faces uploaded from one PBO at per-face offsets, then
sampled with `samplerCube`) shows the same: all faces black in db mode, correct in
lazy mode.

## Observed vs expected

- `glGetError()` stays 0 in both modes.
- `ZINK_DESCRIPTORS=lazy`: upload works.
- `ZINK_DEBUG=noshobj` (disable `EXT_shader_object`): upload works.
- `ZINK_DEBUG=nopc` (disable precompilation): upload works.
- `ZINK_DESCRIPTORS=db` (default on this driver): upload produces zeros.
- `glFinish()`, explicit `glPixelStorei(GL_UNPACK_ROW_LENGTH / IMAGE_HEIGHT /
  ALIGNMENT)` do not change anything.

## Analysis

The upload draw is `prog->is_separable` with `prog->base.uses_shobj`; zink does
not create a `VkPipeline` for it. `zink_draw.cpp:update_gfx_pipeline()` binds the
precompiled shader objects directly:

```c
VKCTX(CmdBindShadersEXT)(bs->cmdbuf, ZINK_GFX_SHADER_COUNT, stages,
                         ctx->curr_program->objects);
```

For internal shaders `gfx_shader_init_job()` precompiles a separable shader
(`zink_shader_compile_separate()`), which remaps descriptors: `set = stage`
(fragment -> 4), sampler bindings shifted by +1 (texel buffer -> binding 129).
`update_separable()` writes the texel buffer `VkDescriptorAddressInfoEXT`
(`address = buffer BDA + offset`, `range`, `format`) into the descriptor buffer
for that layout and calls `vkCmdSetDescriptorBufferOffsetsEXT(layout, set 4,
offset 0)`.

Instrumentation shows the setup is self-consistent:

```
ZINK_DB_PIPE create stage=4 internal=1 pg=0 prec_dsl=0x… setCount=5 set[stage]=0x…
ZINK_DB_PIPE layout set=4 dsl=0x…                    /* same handle */
ZINK_DB_PIPE draw stage=4 prec_dsl=0x… base_dsl=0x…  /* same handle */
ZINK_DB_DESC separable: layout_off=0 desc_off=0 ai_addr=0xce40000 ai_range=16384 ai_fmt=37
ZINK_DB_DESC bind: set_idx=4 db_offset=0
readback: 0,0,0,0
```

So the descriptor data, the descriptor buffer offset, and the `set 4` binding are
all correct, and the shader object, program pipeline layout, and `update_separable`
use the same `VkDescriptorSetLayout` handle. The ordinary (non-shader-object)
render path with the same values works (e.g. `ZINK_DEBUG=noshobj`).

Note that zink creates the internal fragment shader object with
`pSetLayouts[0..3] = NULL` and only `pSetLayouts[4] = precompile.dsl` (and the
internal vertex shader object with no set layouts at all). A standalone Vulkan
reproducer using a normal `VkPipeline` with the same layout shape (5 sets, text
buffer at set 4/binding 129, descriptor buffer) reads back the expected data on
this driver, so the failure appears specific to the shader-object draw path (or
to some interaction between the shader object and the descriptor buffer bind that
validation does not cover).

## Proposed fix

Skip the separable precompile for driver-internal shaders; they fall back to the
normal program-level compilation/layout path, which is what `ZINK_DEBUG=nopc`
does globally:

```c
if (zs->info.separate_shader && zink_descriptor_mode == ZINK_DESCRIPTOR_MODE_DB &&
    !zs->info.internal &&
    (screen->info.have_EXT_shader_object || ...)) {
    ...
}
```

Application shaders keep the shader-object + descriptor-buffer path. Verified
locally: with this change the PBO uploads work (`--pbo2d` and cube variants);
without it they fail again on the same build.

## Workarounds (before a real fix)

| Setting | Effect |
|---|---|
| `ZINK_DESCRIPTORS=lazy` | keeps shader objects, disables descriptor buffers |
| `ZINK_DEBUG=noshobj` | keeps descriptor buffers, disables shader objects |
| `ZINK_DEBUG=nopc` | keeps both, disables precompilation (more compile stutter) |
