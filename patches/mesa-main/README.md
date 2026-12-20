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
- `00-zink-swapchain-outofdate.patch`
- `00-windows-shader-cache-db.patch`
- `02-wgl-no-error.patch`
- `03-wgl-kopper-loader-info.patch`
- `04-wgl-framebuffer-refresh.patch`
- `05-util-futex-timeout.patch`
- `06-zink-cache-key-build-id.patch`
- `07-zink-vblank-present.patch`
- `08-zink-fifo-latest-ready.patch`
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

### Zink Win32 swapchain out-of-date handling

- `00-zink-swapchain-outofdate.patch` treats `VK_ERROR_OUT_OF_DATE_KHR`
  returned by `QueuePresentKHR` as a swapchain resize trigger, matching the
  existing `VK_SUBOPTIMAL_KHR` handling. This covers borderless fullscreen and
  borderless maximized startup changes where the window surface changes but the
  WGL framebuffer size has not yet propagated to the swapchain resource.

### WGL framebuffer size refresh

- `04-wgl-framebuffer-refresh.patch` queries the window client size again at
  the start of `stw_st_framebuffer_validate()`. This catches borderless
  fullscreen or borderless-maximized transitions that happen without a usable
  `WM_WINDOWPOSCHANGED` notification, so the WGL frontend and swapchain
  resource see the new window size before the next frame is drawn.

### Zink FIFO_LATEST_READY present mode

- `08-zink-fifo-latest-ready.patch` enables the promoted
  `VK_EXT_present_mode_fifo_latest_ready` extension (or its KHR name when the
  driver exposes it) and tracks the mode separately because its enum value
  does not fit the existing 32-bit `present_modes` bitmask.
- On Windows, vsync (`interval > 0`) now prefers
  `VK_PRESENT_MODE_FIFO_LATEST_READY_KHR` when available, falling back to
  `VK_PRESENT_MODE_FIFO_KHR`. Adaptive vsync and unsynced modes keep their
  existing priority, with FIFO_LATEST_READY preferred before MAILBOX when it is
  the remaining tear-free fallback. The non-Windows WSI selection gets the
  same preference.

### Zink present mode environment override

- `09-zink-present-mode-env.patch` makes Zink's kopper present-mode selection
  honor `MESA_VK_WSI_PRESENT_MODE`, using the existing values `fifo`,
  `relaxed`, `mailbox`, and `immediate`, plus `fifo_latest_ready` for the new
  mode.
- The override takes priority over `glfwSwapInterval` and the default
  interval-based selection, including when the swap interval changes later.
  An invalid or unsupported value logs an error and keeps the default
  interval-based selection.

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
