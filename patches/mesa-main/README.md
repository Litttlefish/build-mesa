# Mesa main / 27 patch series

Target source: `D:\gits_repos\mesa`

- Base: Mesa `main`, commit `50a5c87dc1d6f7ae03f978c3f2f8c6ba704822f8`
  (`27.0.0-devel`). The patches were originally rebased against
  `7fb148e3c7381f7d093cc7bff94ffdbe547a2fd7`; the full sequence was also
  verified to apply cleanly to `09b61e57` and this newer head.
- The folder is intended to be copied into `build-mesa\patches` as a separate
  patch set for the main/27 build.
- This is the new sequence; stable 26.3.2 patches remain in
  `mesa-win-patch-series` and `mesa-debug`.

## Status

The whole sequence has been rebased and the following order was verified to
apply cleanly to a clean checkout of the above main commit:

- `00-gallium-static-build.patch`
- `00-zink-static-build.patch`
- `00-zink-swapchain-fix.patch`
- `00-windows-shader-cache-db.patch`
- `02-wgl-no-error.patch`
- `03-wgl-kopper-loader-info.patch`
- `05-util-futex-timeout.patch`
- `06-zink-cache-key-build-id.patch`
- `07-zink-vblank-present.patch`
- `08-util-thread-names.patch`
- `10-win-thread-priorities.patch`
- `experiment-zink-win-clientptr.patch` (experimental; replaces
  `11-zink-disable-clientptr-windows.patch` while testing)
- `13-zink-avoid-texel-buffer-sso.patch`
- `experiment-zink-update-barriers-batch.patch`

The compatibility audit against the above main checkout is:

### Already upstream in main / drop from this sequence

- `01-glthread-wgl.patch` (official WGL glthread is in main)
- `04-util-barrier-serial.patch` (main already destroys the barrier from
  `util_queue_finish`)
- `experiment-zink-lazy-barrier.patch` (main already has the 5-barrier merge;
  the cross-call OR accumulation was already removed)
- `5b40ac6`, `7f0a61`, `4accb548`, `8bda1e8`, `af202e`
- The 26.3.2 official-glthread and vtn test patches

### Removed after testing

- `experiment-zink-function-barrier-batch.patch` was tested and removed: it
  causes a native crash in Minecraft 26.3 during texture upload
  (`glTexSubImage2D` in `Render thread`).

### No-error merge

- `02-wgl-no-error.patch` replaces the former `02-stw-no-error.patch` and
  `09-wgl-no-error-attribute.patch`.
- Both the global `MESA_NO_ERROR` / `mesa_no_error` context opt-in and the
  WGL/EGL `WGL_ARB_create_context_no_error` extension advertisement and
  attribute handling now use the same `stw_no_error_enabled()` gate.
  With `MESA_NO_ERROR=0`, the WGL extension is not advertised and the
  attribute does not enable a no-error context.

### Experimental Windows client pointer

- `experiment-zink-win-clientptr.patch` keeps the existing Linux
  `VK_EXT_map_memory_placed` path, but on Windows supports the
  driver-selected-address form of `map_client_pointer` through a normal
  `vkMapMemory` of host-visible VRAM.
- It is disabled by default. Set `ZINK_WINDOWS_CLIENTPTR=1` to enable it for
  testing; it also requires Zink to detect a resizable BAR and a visible VRAM
  heap. `PIPE_USAGE_STREAM` client-pointer resources are allowed to use that
  visible VRAM even when it is not coherent. Explicit
  `glAddClientPointerRangeMESA` address ranges are not supported by this
  Windows path.

### Rebase notes

- The Windows shader cache DB patch only needed its `u_string.c` hunk adjusted
  for main's new `strdup_wstr_utf8()` implementation; the rest applied with
  line offsets.
- The update-barriers batching patch was adapted to main's current
  `zink_update_barriers()` structure. Its batching scope remains
  function-internal.
