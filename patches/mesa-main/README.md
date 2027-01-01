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
- `09-zink-present-mode-env.patch`
- `08-util-thread-names.patch`
- `10-win-thread-priorities.patch`
- `experiment-zink-fence-poll-no-flush.patch`
- `experiment-zink-subdata-cmd-update.patch`
- `13-zink-avoid-texel-buffer-sso.patch`
- `experiment-zink-update-barriers-batch.patch`
- `14-zink-lazy-fence-tc-sync.patch`
- `15-zink-inline-idle-flush.patch`
- `16-zink-fence-lazy-sync-fix.patch`
- `17-zink-second-batch-tweaks.patch`
- `18-wgl-zink-async-end-of-frame.patch`
- `19-wgl-single-glthread-finish.patch`
- `20-zink-mailbox-present-mode.patch`
- `21-util-highres-sleep.patch`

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

### Zink present mode selection

- `07-zink-vblank-present.patch` only selects `FIFO` and `IMMEDIATE` on
  Windows. Swap interval zero, and the adaptive `-1` fallback, select
  `IMMEDIATE` when the surface supports it, otherwise `FIFO`. A positive
  interval selects `FIFO`.
- `20-zink-mailbox-present-mode.patch` restores `MAILBOX` as the next fallback
  when the interval is zero or negative and `IMMEDIATE` is unsupported. This
  follows Kopper's non-Wayland interval-zero mapping. `FIFO_RELAXED` and
  `FIFO_LATEST_READY` remain unselected. The former
  `08-zink-fifo-latest-ready*.patch` files stay removed.

### Zink present mode environment override

- `09-zink-present-mode-env.patch` makes Zink's kopper present-mode selection
  honor `MESA_VK_WSI_PRESENT_MODE`, with only `fifo` and `immediate` accepted.
  Any other value logs an error and keeps the interval-based selection.
  `20-zink-mailbox-present-mode.patch` extends the accepted values with
  `mailbox`.
- The override chooses the kopper WSI's Vulkan present mode; it does not
  replace the WGL swap interval state. `glfwSwapInterval` and
  `wglSwapIntervalEXT` still store the interval, and the interval is still
  forwarded to Zink, but the environment variable keeps the selected present
  mode fixed when the interval changes later. An invalid or unsupported value
  logs an error and keeps the default interval-based selection. On Windows
  the value is read with `GetEnvironmentVariableA`, so launchers that set it
  after the C runtime has cached its environment are also supported.

### Zink lazy fence sync and inline idle flush

- `14-zink-lazy-fence-tc-sync.patch` ports the lazy `threaded_context_unwrap_sync()`
  behavior for `zink_fence_finish()`. A signalled fence from an older frame no
  longer drains the complete threaded-context queue. Unready fences and
  deferred fences whose batch has not been submitted still synchronize.
  Together with our existing zero-timeout `ZINK_POLL_NO_FLUSH` path, the
  unready zero-timeout poll keeps its early return.
- `15-zink-inline-idle-flush.patch` adds both halves of the idle finish flush:
  `u_threaded_context` submits `PIPE_FLUSH_HINT_FINISH` inline when the frontend
  batch is idle, and Zink submits a waited-on flush inline when no flush-queue
  jobs are outstanding. Flush-queue jobs now carry an atomic completion count
  and a completion callback. The patch is based on the corresponding
  aurora-silicon/mesa PRs 1397, 1398, and 1399.
- `16-zink-fence-lazy-sync-fix.patch` follows up the PR 1397 review blocker.
  The deferred-fence submit count is now read under the batch usage mutex, the
  fast path no longer reads `ctx->deferred_fence` without synchronization, and
  the fence/deferred-context pointers use atomic publication.
- `17-zink-second-batch-tweaks.patch` contains the low-to-medium-cost items:
  the non-MSAA multi-batch renderpass release (PR 1407/909), descriptor-buffer
  push UBO updates only for active shader stages (PR 1403/909), skip the
  redundant UBO read barrier when the access already matches (PR 1402), and
  skip rebinding unchanged vertex buffers (PR 1400). The renderpass path only
  affects drivers where `track_renderpasses` is enabled, or `ZINK_DEBUG=rp`.

### WGL Zink async end-of-frame flush

- `18-wgl-zink-async-end-of-frame.patch` adds `ST_FLUSH_ASYNC` to WGL's
  end-of-frame flush when the active driver is Zink. This matches the DRI
  kopper window path: the flush is queued for the threaded-context driver
  thread, and `zink_flush_frontbuffer()` still synchronizes the threaded
  context before queuing the present. The submit/present order is preserved,
  while the `flush_completed` wait on the submit-queue job is removed.
  Complete removal of the threaded-context synchronization in
  `zink_flush_frontbuffer()` is a larger follow-up and is not part of this
  patch.
- `19-wgl-single-glthread-finish.patch` removes the duplicate glthread drain
  from WGL SwapBuffers. `stw_wglSwapBuffers()` still finishes glthread before
  taking the framebuffer lock, but now passes that fact into
  `stw_framebuffer_swap_locked()` and `stw_st_flush()` so the latter does not
  call `_mesa_glthread_finish()` again. Other callers such as WGL make-current
  and the EGL-over-WGL swap path pass the flag reflecting whether they already
  drained glthread; EGL-over-WGL keeps its existing one drain inside
  `stw_st_flush()`.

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

### Windows high-resolution sleep

- `21-util-highres-sleep.patch` uses a high-resolution waitable timer in
  Windows `os_time_sleep()` instead of `Sleep()`. A regular `Sleep()` waits for
  the next system timer tick, rounding short waits up to roughly 15.6 ms and
  capping frame rate in the upstream reporter's Windows VM around 63 fps. It
  falls back to `Sleep()` when timer creation fails or high-resolution timers
  are unsupported. This applies upstream MR 47923 ahead of merge.
