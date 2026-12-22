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
- `04-wgl-framechanged.patch`
- `05-util-futex-timeout.patch`
- `06-zink-cache-key-build-id.patch`
- `07-zink-vblank-present.patch`
- `08-zink-fifo-latest-ready.patch`
- `08-zink-fifo-latest-ready-mapping.patch`
- `09-zink-present-mode-env.patch`
- `08-util-thread-names.patch`
- `10-win-thread-priorities.patch`
- `experiment-zink-fence-poll-no-flush.patch`
- `experiment-zink-subdata-cmd-update.patch`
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
- The Windows client-pointer experiment (`experiment-zink-win-clientptr.patch`)
  and `11-zink-disable-clientptr-windows.patch` were removed after testing
  showed no observable difference. The upstream Windows path is left
  unchanged.

### No-error merge

- `02-wgl-no-error.patch` replaces the former `02-stw-no-error.patch` and
  `09-wgl-no-error-attribute.patch`.
- Both the global `MESA_NO_ERROR` / `mesa_no_error` context opt-in and the
  WGL/EGL `WGL_ARB_create_context_no_error` extension advertisement and
  attribute handling now use the same `stw_no_error_enabled()` gate.
  With `MESA_NO_ERROR=0`, the WGL extension is not advertised and the
  attribute does not enable a no-error context.

### Zink fence polling default-on

- `experiment-zink-fence-poll-no-flush.patch` makes the zero-timeout
  no-forced-flush path the default. When a threaded fence is not ready it
  queues the threaded-context batch asynchronously instead of synchronously
  draining it, and skips the deferred-batch flush. Set
  `ZINK_POLL_NO_FLUSH=0` to restore upstream behavior.

### WGL borderless frame-change notification

- `04-wgl-framechanged.patch` makes the WGL `WM_WINDOWPOSCHANGED` handler
  query the client size for `SWP_FRAMECHANGED` notifications. Removing window
  borders keeps the outer window position and size unchanged, so callers such
  as Special K send only `SWP_FRAMECHANGED`; the previous `SWP_NOMOVE` and
  `SWP_NOSIZE` filter discarded that notification even though the client area
  changed.

### Zink FIFO_LATEST_READY present mode

- `08-zink-fifo-latest-ready.patch` enables the promoted
  `VK_EXT_present_mode_fifo_latest_ready` extension (or its KHR name when the
  driver exposes it) and tracks the mode separately because its enum value
  does not fit the existing 32-bit `present_modes` bitmask.
- `08-zink-fifo-latest-ready-mapping.patch` corrects the mode selection:
  `VK_PRESENT_MODE_FIFO_LATEST_READY_KHR` can release multiple images per
  vblank, so it is not a vsync cap. Vsync (`interval > 0`) keeps plain FIFO;
  adaptive vsync keeps RELAXED, IMMEDIATE, and then FIFO. FIFO_LATEST_READY is
  only used as a lower-latency tear-free fallback for unsynced (`interval == 0`)
  presenting when IMMEDIATE is unavailable, before MAILBOX. The non-Windows WSI
  selection gets the same preference.

### Zink present mode environment override

- `09-zink-present-mode-env.patch` makes Zink's kopper present-mode selection
  honor `MESA_VK_WSI_PRESENT_MODE`, using the existing values `fifo`,
  `relaxed`, `mailbox`, and `immediate`, plus `fifo_latest_ready` for the new
  mode.
- The override chooses the kopper WSI's Vulkan present mode; it does not
  replace the WGL swap interval state. `glfwSwapInterval` and
  `wglSwapIntervalEXT` still store the interval, and the interval is still
  forwarded to Zink, but the environment variable keeps the selected present
  mode fixed when the interval changes later. An invalid or unsupported value
  logs an error and keeps the default interval-based selection.

### Experimental Zink buffer-subdata command update

- `experiment-zink-subdata-cmd-update.patch` enables
  `ZINK_SUBDATA_CMD_UPDATE` by default. Set `ZINK_SUBDATA_CMD_UPDATE=0` to
  disable it. The path uses `vkCmdUpdateBuffer` in
  `zink_buffer_subdata()` when `zink_buffer_map()` would have to stage:
  non-host-visible / `PIPE_RESOURCE_FLAG_DONT_MAP_DIRECTLY` buffers, or a
  host-visible buffer whose GPU use is not complete yet. Unsynchronized,
  persistent and user-pointer buffers keep the map path. Updates also require
  4-byte alignment and respect the Vulkan 65536-byte limit.
- `ZINK_TC_BUFFER_SUBDATA_BYTES=N` overrides the threaded-context buffer
  subdata threshold for testing Q12b. The default remains
  `TC_MAX_SUBDATA_BYTES` (320); do not raise it by default because larger
  queued updates can cause batch pressure. The override is capped at 8192 to
  keep a single queued update inside one tc batch. The texture-subdata
  threshold is unchanged.

### Rebase notes

- The Windows shader cache DB patch only needed its `u_string.c` hunk adjusted
  for main's new `strdup_wstr_utf8()` implementation; the rest applied with
  line offsets.
- The update-barriers batching patch was adapted to main's current
  `zink_update_barriers()` structure. Its batching scope remains
  function-internal.

### Experimental Zink DXGI present backend

`experiment-zink-dxgi.patch` is a prototype that is **not in the default
sequence**. Apply it after the 19 active patches and launch with
`ZINK_DXGI=1`. `zink_dxgi.cpp` creates a D3D12 device and a flip-model DXGI
swapchain matching the Vulkan adapter LUID. It uses `vk_dxgi`'s blit mode: Zink
renders to one shared Vulkan image, and the D3D12 queue copies it into the
current DXGI backbuffer before `Present`. The prototype currently makes the
present synchronous with `vkQueueWaitIdle`; it validates the window and present
path, not performance. `VK_KHR_external_semaphore_win32` with a D3D12 fence is
not wired into this first Zink prototype yet, although the standalone probe
verified that D3D12 fence import into a Vulkan timeline semaphore works.

The patch adds `zink_dxgi.cpp` and `vk_dxgi.h` under
`src/gallium/drivers/zink`, adds `d3d12` and `dxgi` libraries for Windows, and
keeps the existing Vulkan WSI path when `ZINK_DXGI` is unset. The standalone
direct-backbuffer probe is under `mesa-debug/zink-dxgi-probe`; its 120-frame
successful run on the RTX 5060 is recorded in
`mesa-debug/zink-dxgi-probe/result.txt`. The prototype has not been compiled as
part of Mesa in this workspace, so the first Actions run should be treated as a
compilation and bring-up test.

`experiment-zink-dxgi-fence.patch` is the second-stage patch and applies after
`experiment-zink-dxgi.patch`. It removes the synchronous `vkQueueWaitIdle` from
the DXGI present path. Zink's batch submission now signals `vk_dxgi`'s
timeline semaphore at the per-frame value returned by `dvk_acquireImage`, and
the D3D12 queue waits on the corresponding fence value before copying the
shared image and presenting. The readback present path also supplies the
timeline value, and the DXGI displaytarget disables Zink's async present-fence
path. The first-stage patch remains the smaller bring-up target.

The second-stage wrapper was also run standalone on the RTX 5060. A Vulkan
submit signaled `vk_dxgi`'s timeline semaphore and `zink_dxgi_present()` waited
on the corresponding D3D12 fence value; 120 frames completed successfully. The
result is in `mesa-debug/zink-dxgi-probe/result-fence.txt`. The full Zink batch
submission and Mesa build still need an Actions compile and run.

`experiment-zink-dxgi-recreate.patch` is the third-stage patch and applies
after the fence patch. It destroys the old DXGI swapchain before creating a new
one for a resize/fullscreen transition, instead of creating the replacement
while the old flip swapchain is still attached to the HWND. If
`dvk_acquireImage` times out after a window/context transition, Zink rebuilds
the swapchain once and retries; if that also fails, the displaytarget is
killed back to a normal resource rather than waiting on the stale frame-latency
object indefinitely.
