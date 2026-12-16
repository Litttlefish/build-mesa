# Official glthread test patch set

This is a test-only path: replace our custom WGL glthread implementation with
the upstream WGL glthread series while keeping the custom 32-batch glthread
queue tuning.

## Important

Do not apply this directory on top of a tree that already has
`01-glthread-wgl.patch`, `02-stw-no-error.patch`, or
`09-wgl-no-error-attribute.patch` applied. The upstream glthread patches replace
the first one, and `05-wgl-no-error.patch` /
`06-wgl-no-error-attribute.patch` are rebased versions of the latter two so
that they do not depend on the old `01` file context.

Also, `5b40ac6` (`wgl: don't wait for the gpu on zink swaps`) is already present
in Mesa 26.3.2, so there is no separate patch for it here.

## Apply order

Start from clean Mesa 26.3.2 and apply:

1. The usual prerequisite patches:
   - `gallium-static-build.patch`
   - `zink-static-build.patch`
   - `zink-swapchain-fix.patch`
   - `windows-shader-cache-db.patch`
2. The formal patch series, but skip:
   - `01-glthread-wgl.patch`
   - `02-stw-no-error.patch`
   - `09-wgl-no-error-attribute.patch`
3. This directory in order:
   - `01-u-driconf-glthread.patch`
   - `02-wgl-parse-driver-driconf.patch`
   - `03-wgl-glthread.patch`
   - `04-glthread-queue-tuning.patch`
   - `05-wgl-no-error.patch`
   - `06-wgl-no-error-attribute.patch`
   - `07-zink-vtn-specialization.patch` (optional; can be applied alone on the
     normal tree instead)
4. The active barrier experiments:
   - `experiment-zink-lazy-barrier.patch`
   - `experiment-zink-update-barriers-batch.patch`
   - `experiment-zink-function-barrier-batch.patch`

## Notes

- Windows builds use Mesa's compiled-in static driconf, not external XML
  files. The official glthread path can read zink's compiled-in
  `mesa_glthread_driver` default after the `8bda1e8` patch, and
  `MESA_GLTHREAD=1/0` still overrides it.
- The official `af202e` glthread patch does not include the extra finish points
  that our old `01` patch had in `egl_wgl.c`, `stw_framebuffer_create`,
  `DrvSetPixelFormat`, and `stw_framebuffer_swap_locked`. For pure WGL testing
  that is the intended comparison; if EGL paths regress, those points need to
  be re-added separately.
- `04-glthread-queue-tuning.patch` keeps the custom `MARSHAL_MAX_BATCHES 32`
  change. It is intentionally separate from the upstream glthread patches.
