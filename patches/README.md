# Mesa Windows (zink) 补丁系列

面向 `build-mesa` 这类 Windows 静态 zink 构建。本系列是 **12 个补丁**（`01`–`11` 与 `13`；`12` 是历史 workaround，留在 `mesa-debug/` 作记录），依赖 `build-mesa/patches/` 里的 4 个前置补丁（按构建脚本顺序）：

```
gallium-static-build.patch → zink-static-build.patch → zink-swapchain-fix.patch → windows-shader-cache-db.patch
```

依赖关系（实测）：

- `01 → 02`：`02` 复用 `01` 引入的 `util/u_debug.h`；
- `01 + 02 → 09`：`09` 改的 `stw_context.c` 区域来自 `02`；
- `03 → 07`：`07` 依赖 `03` 填的 `initial_swap_interval`（否则是栈垃圾）；
- `04`、`05`、`06`、`08`、`10`、`11`、`13` 独立；`06` 只在 `ENABLE_SHADER_CACHE`（即 `windows-shader-cache-db` + `-Dshader-cache=enabled`）下有意义；
- `07` 与 `01` 没有强制顺序（改同一个文件的不同区域），实测单独应用也成功。

```bat
cd mesa-26.3.x
git -C . apply -p1 <path>\01-glthread-wgl.patch
git -C . apply -p1 <path>\02-stw-no-error.patch
git -C . apply -p1 <path>\03-wgl-kopper-loader-info.patch
git -C . apply -p1 <path>\04-util-barrier-serial.patch
git -C . apply -p1 <path>\05-util-futex-timeout.patch
git -C . apply -p1 <path>\06-zink-cache-key-build-id.patch
git -C . apply -p1 <path>\07-zink-vblank-present.patch
git -C . apply -p1 <path>\08-util-thread-names.patch
git -C . apply -p1 <path>\09-wgl-no-error-attribute.patch
git -C . apply -p1 <path>\10-win-thread-priorities.patch
git -C . apply -p1 <path>\11-zink-disable-clientptr-windows.patch
git -C . apply -p1 <path>\13-zink-avoid-texel-buffer-sso.patch
```

`02` 单独应用会失败（`stw_context.c` 上下文不匹配）；如果只需要 `no_error`、不需要 glthread，可自行在 02 基础上补上 `util/u_debug.h` 的 include 单独使用。

> 早期的 `03-uqueue-fence-fastpath.patch` 已撤回：Windows 在 `min-windows-version >= 8` 时走 FUTEX fence，其 `_util_queue_fence_wait` 本来就有原子快路径；原补丁改的是 `UTIL_QUEUE_FENCE_STANDARD` 分支，在本构建里是死代码。

---

## 01-glthread-wgl.patch

**改的文件**：`stw_context.c`、`stw_context.h`、`stw_framebuffer.c`、`stw_device.c`、`glthread.h`、`egl_wgl.c`

**根因修复**：WGL 前端从未设置 `pipe_frontend_screen::set_background_context`。glthread 的 worker 线程启动时会调用 `st_set_background_context()`，而 release 构建里 `assert` 被编译掉，于是走成一次空指针调用，表现为 `c0000005 @ RIP=0`。本次补齐这个回调。

**接线**：在 `stw_create_context_attribs()` 末尾调用 `_mesa_glthread_init()`。默认开启，优先级与 DRI 前端一致：

1. CPU 少于 4 核、或有大小核且大核少于 5 个时关闭；
2. `MESA_GLTHREAD` 环境变量一旦设置则覆盖上面两条（`MESA_GLTHREAD=0` 可关闭）。

**同步点**：`stw_destroy_context`、`stw_make_current`、`DrvSwapBuffers`、`DrvSetPixelFormat`、`stw_framebuffer_create`。判定原则：凡是应用线程必须看到 GL 已执行完、或者 worker 可能仍在读写旧资源的位置。

**EGL 同样会开 glthread**（`egl_wgl.c` 的 `wgl_create_context()` 也走 `stw_create_context_attribs()`），所以共享的 `stw_framebuffer_swap_locked()` 顶部也加了 `_mesa_glthread_finish`（EGL 的 `wgl_swap_buffers` 直接调它），并在 `egl_wgl.c` 的 `wgl_wait_client()`、`wgl_create_sync_khr()`、`wgl_destroy_surface()` 里补齐 finish。只用 opengl32.dll 时这些是冗余的（queue 空时立即返回），但 SDL/EGL 应用不会踩到 worker 与 present/flush 抢 `pipe_context` 的问题。

**队列参数**（`src/mesa/main/glthread.h`）：

- `MARSHAL_MAX_CMD_BUFFER_SIZE` 保持 8 KB；
- `MARSHAL_MAX_BATCHES` 8 → 32（每个 context 256 KB 队列容量）。

实测 32×8 与 16×16（同为 256 KB 容量）相比，32×8 的帧时间波动略好且延迟更低，因此采用 32×8。`MESA_GLTHREAD=0` 是唯一需要的回退开关。

---

## 02-stw-no-error.patch

**改的文件**：`stw_context.c`

把 `GL_KHR_no_error` 接到 WGL 前端，与 DRI 前端行为一致：

```c
if (debug_get_bool_option("MESA_NO_ERROR", false) ||
    driQueryOptionb(&stw_dev->option_cache, "mesa_no_error"))
   attribs.flags |= ST_CONTEXT_FLAG_NO_ERROR;
```

**默认不影响任何行为**，只有显式开启才生效：

- 环境变量：`MESA_NO_ERROR=1`
- 或 driconf：`mesa_no_error = true`

注意 Windows 上 `xmlconfig` 被 meson 强制关闭（`meson.build:1920-1922`），运行时只解析编译期静态表（`driconf_static.h`），用户自己的 `drirc`/按应用覆盖不可用；`mesa_no_error` 的静态条目仍会生效。

开启后 Mesa 跳过每次调用后的错误检查，CPU 受限场景可以省几个百分点。代价是 `glGetError` 不再报告真实错误，所以**调试期不要开**，确认功能正常后再用于性能测试。

---

## 03-wgl-kopper-loader-info.patch

**改的文件**：`stw_st.c`

`stw_st_framebuffer_validate_locked()` 里的 `struct kopper_loader_info loader_info;` 是未初始化的栈变量，`stw_st_fill_private_loader_data()` 只写了 surface 字段和 `has_alpha`。结果 zink 读到的 `present_opaque`、`initial_swap_interval`、`compression` 都是栈垃圾：

- `zink_kopper.c:316` 用 `present_opaque` 选 `compositeAlpha` → **每次启动随机**；
- `zink_kopper.c:148` 用 `initial_swap_interval` 选 present mode → 一旦接入 swap interval 就会变成"随机 vsync"。

修复：结构体零初始化，`present_opaque = true`（默认 WGL 帧缓冲不透明），`initial_swap_interval` 取**该 drawable 的有效值**：

```c
out->initial_swap_interval = stwfb->fb->swap_interval == -1
   ? stw_dev->swap_interval : stwfb->fb->swap_interval;
```

WGL 的 `fb->swap_interval` 默认就是 -1（沿用全局），行为不变；EGL 在第一次 swap 前调用 `eglSwapInterval(0)` 时首个交换链就能直接用 0，不会先按全局 1 建 FIFO 再重建。

---

## 04-util-barrier-serial.patch

**改的文件**：`u_thread.c`、`u_queue.c`

两处问题：

1. Windows 上没有 `HAVE_PTHREAD`，`util_barrier_wait()` 走 `u_thread.c` 的 condvar 回退实现，而它**对所有 waiter 都返回 true** → `util_queue_finish_execute()` 会在每个 worker 上 `util_barrier_destroy()` 同一个栈对象；
2. 即使只让最后一个 waiter 返回 true，在 execute 里 destroy 仍然与刚被唤醒、还要重新获取 barrier mutex 的其它 waiter 竞争。

修复：

- `u_thread.c`：只让最后一个 waiter 返回 true（与 `pthread_barrier_wait()` 的 `SERIAL_THREAD` 语义一致）；
- `u_queue.c`：`util_queue_finish_execute()` 只做 `util_barrier_wait()`；destroy 移到 `util_queue_finish()` 里、所有 fence 等完之后。

触发面窄（退出/销毁带 >1 线程的 util_queue），但属于确定性 UB。

---

## 05-util-futex-timeout.patch

**改的文件**：`futex.c`

Windows 分支的 `futex_wait()` 把剩余超时按 `(sec 差)*1000 + (nsec 差)/1e6` 直接赋给 `DWORD`：

- deadline 已过时差值为负 → 转成 `0xFFFFFFFF`，恰好是 `INFINITE` → **有限超时变成无限等待**；
- 亚毫秒剩余被截断成 0 → 提前超时。

修复：先算 `int64_t rel_ns`；`<= 0` 时按 **POSIX 约定**返回 `-1` 并设 `errno`（值未变 → `ETIMEDOUT`，值已变 → `EAGAIN`）；否则毫秒向上取整、clamp 在 `INFINITE` 以下；`WaitOnAddress` 失败时同样 `errno = ETIMEDOUT` 并返回 `-1`。调用方 `u_queue.c:135-139` 判断的是 `r < 0 && errno == ETIMEDOUT`，返回正数会让超时变成忙等。调用路径包括 `util_queue_fence_wait_timeout()`（zink 的 `zink_fence.c:122`）。

---

## 06-zink-cache-key-build-id.patch

**改的文件**：`zink_screen.c`

zink 的磁盘缓存 key 只在 `#if HAVE_BUILD_ID` 时哈希驱动 build id，而 `HAVE_BUILD_ID` 依赖 `dl_iterate_phdr`，Windows 为 0 → **重编 zink（换 codegen 相关补丁）后 key 不变，旧 SPIR-V / pipeline 缓存继续命中**，测试会被旧产物污染。

修复：`#else` 分支改用 Windows 已实现的 `disk_cache_get_function_identifier()`（`disk_cache_os.c:46-78`，按模块文件时间哈希）。补丁只在 `ENABLE_SHADER_CACHE` 下有意义（即 `windows-shader-cache-db` 前置补丁 + `-Dshader-cache=enabled`）；`disk_cache_get_function_identifier` 失败时静默跳过，行为退回“key 里没有构建标识”。

---

## 07-zink-vblank-present.patch

**改的文件**：`p_defines.h`、`zink_kopper.c`、`zink_kopper.h`、`zink_context.c`、`stw_ext_swapinterval.c`、`stw_framebuffer.c`、`stw_ext_extensionsstring.c`、`egl_wgl.c`

把 Windows 上硬编码的 `VK_PRESENT_MODE_IMMEDIATE_KHR` 换成跟随应用的 present mode，并关掉 zink 路径上基于 `Sleep()` 的假 vsync：

1. 新增 `PIPE_CONTEXT_PARAM_SWAP_INTERVAL`；`wglSwapIntervalEXT()` 除记录 `stw_dev->swap_interval` 外，经当前上下文的 `pipe_context::set_context_param` 把值转发给驱动；
2. zink 侧 `zink_kopper_set_swap_interval_all()` 遍历 `screen->dts`，对每个 displaytarget 重算 present mode；已有交换链由 `zink_kopper_present()` 末尾的 `present_mode != scci.presentMode` 检查自动重建；
3. Windows 的映射与其它平台一致：`interval == 0` → IMMEDIATE（不可用则 MAILBOX，再退 FIFO）；`interval > 0` → FIFO；**`interval == -1`（adaptive vsync，`WGL_EXT_swap_control_tear`）→ `FIFO_RELAXED`**（不可用则 IMMEDIATE），并在扩展字符串里 advertise `WGL_EXT_swap_control_tear`；
4. `stw_framebuffer_swap_locked()` 对 zink 不再调用 `wait_swap_interval()`，而是在 swap 时把有效 interval 转发给驱动（缓存上次值，只有变化才调用）。这一条同时覆盖 EGL：`eglSwapInterval()` 只把值存到 drawable，swap 时才能拿到 pipe；
5. `egl_wgl.c` 的 `wgl_swap_interval()` 接受 `-1`（adaptive），并把 `-1` 同时写进全局 `stw_dev->swap_interval`，避免与 `stw_framebuffer::swap_interval == -1` 的“沿用全局”哨兵冲突；
6. 应用在创建交换链之前调用 `wglSwapIntervalEXT()` 的情况由 `03` 填入的 `initial_swap_interval` 覆盖；没有当前上下文时设置也不会丢。

**默认行为**：`DRI_CONF_WGL_SWAP_INTERVAL(1)`，所以未调用任何 swap interval 接口的应用默认拿 **FIFO（vsync on）**；GLFW 在创建上下文后会设 0/1，因此 Minecraft 之类跟随应用设置。

行为：vsync 跟随应用。关掉时可能撕裂、帧率不设上限；开启时对齐 vblank，延迟约 +1 帧（FIFO + DWM）；adaptive（-1）在准时帧上对齐 vblank、迟到帧允许撕裂。有 SK 注入时 SK 会覆盖成 mailbox，此时本补丁主要收益是去掉多余的 Sleep。

---

## 08-util-thread-names.patch

**改的文件**：`u_thread.c`

`u_thread_setname()` 整段在 `#if defined(HAVE_PTHREAD)` 里，Windows 上落到 `(void)name;`，所以 mesa 创建的所有线程（`gl`、`zfq` 等 util_queue 线程）都没有名字，调试器和 ETW 里只能看到模块 + 偏移。

修复：加 `#elif DETECT_OS_WINDOWS` 分支，`MultiByteToWideChar` 转宽字符后调 `SetThreadDescription(GetCurrentThread(), ...)`。

`SetThreadDescription` 是 Win10 1607+ 的导出，直接 import 会把 DLL 的**运行时下限**抬到 Win10（构建仍写 `min-windows-version=8`），所以用 `GetProcAddress(GetModuleHandleA("kernel32.dll"), ...)` 动态解析：Win8/8.1 上只是没有线程名，不会加载失败。

另外把 `util_queue_init()` 拼进去的 `<process>:` 前缀去掉：`u_queue.h` 的 `name[14]` 是为 Linux 15 字节 comm 限制设计的（13 字符 + 2 位线程号），进程名过长时会被截断——例如 `gdrv` 队列在 javaw 下会拼成 `javaw.ex:gdrv0`。`SetThreadDescription` 没有长度限制，所以 Windows 分支取最后一个 `:` 之后的部分，最终名字是干净的 `gdrv0`、`gl0`、`zfq0`、`zcfq0`…。

---

## 09-wgl-no-error-attribute.patch

**改的文件**：`stw_context.c`、`stw_context.h`、`stw_ext_context.c`、`stw_ext_extensionsstring.c`、`egl_wgl.c`（依赖 `01`/`02`）

把 `GL_KHR_no_error` 的 **WGL/EGL 属性通道**补上，与 `MESA_NO_ERROR` 环境变量并存：

1. `stw_ext_context.c` 解析 `WGL_CONTEXT_OPENGL_NO_ERROR_ARB`（`wglext.h:76`，`0x31B3`）；
2. `stw_create_context_attribs()` 增加 `BOOL no_error` 参数（用 `BOOL` 而不是 `bool`：MSVC 的 C 模式下这个头文件里没有 `<stdbool.h>`，`bool` 会直接报 C2081），`02` 的判定变成 `no_error || MESA_NO_ERROR || mesa_no_error`；三个调用点全部更新：`stw_context.c`（DrvCreateContext）、`stw_ext_context.c`（wglCreateContextAttribsARB）、`egl_wgl.c`（EGL 的 WGL 驱动，传 `_EGLContext::NoError`，对应 `EGL_CONTEXT_OPENGL_NO_ERROR_KHR`）；
3. 扩展字符串 advertise `WGL_ARB_create_context_no_error`，GLFW 的 `GLFW_CONTEXT_NO_ERROR` 之类才能走到这条路径；
4. EGL 侧 advertise `EGL_KHR_create_context_no_error`（`egl_wgl.c` 的 `wgl_initialize_impl()`），否则应用按规范查不到扩展就不会传 `EGL_CONTEXT_OPENGL_NO_ERROR_KHR`。

Windows 上 EGL 的 robustness（`EGL_EXT_create_context_robustness`）仍缺，属另一件事。

---

## 10-win-thread-priorities.patch

**改的文件**：`u_queue.h`、`u_queue.c`、`zink_screen.c`

`UTIL_QUEUE_INIT_USE_MINIMUM_PRIORITY` 原来只在 `#if defined(__linux__)` 下生效（`nice(19)`），Windows 上是死代码；`disk_cache` 已经在请求这个 flag 却没人消费。同时 zink 的三个队列都没有优先级设置。

修复：

- `u_queue.h` 新增 `UTIL_QUEUE_INIT_USE_MAXIMUM_PRIORITY`；
- `u_queue.c` 加 `#elif defined(_WIN32)` 分支：`MINIMUM` → `THREAD_PRIORITY_BELOW_NORMAL`，`MAXIMUM` → `THREAD_PRIORITY_ABOVE_NORMAL`（仅 `nr_cpus >= 4` 时生效，避免少核机器上抢应用线程）；`u_queue.c` 补 `<windows.h>`；
- `zink_screen.c`：`zfq`（提交/present）用 `MAXIMUM`，`zcq`/`zcfq`（磁盘缓存写/读，共 5 个线程）用 `MINIMUM`。`disk_cache` 的 `disk$N` 队列自动获得 `BELOW_NORMAL`。

预期：提交线程更及时、缓存/编译线程不与渲染抢 CPU；收益用帧时间 A/B（平均帧 + 1% low）验证，少核机器上可能无感甚至略差。SK 只改渲染线程优先级，不会覆盖这些队列。

---

## 11-zink-disable-clientptr-windows.patch

**改的文件**：`zink_screen.c`

`caps->map_client_pointer` 只按 `VK_EXT_map_memory_placed` + `memoryMapPlaced` + `memoryUnmapReserve` 判断就置 true，而 `zink_bo.c` 的 client-pointer 回收路径在 Windows 上是 `UNREACHABLE("client ptr not supported on Windows")`（依赖 `mprotect`）。目前 Windows 驱动基本不暴露该扩展，所以是潜在雷；加 `!DETECT_OS_WINDOWS` 保护，属于免费保险，不改变现有行为。

---

## 已修复：shobj + db 下 PBO 纹理上传全零（13）

原先 zink 在 **shader object + descriptor buffer** 下，PBO 纹理上传（Mesa `st_TexSubImage()` → `try_pbo_upload()`，即 RenderPearl 的 `copyBufferToTexture`）会静默失效，纹理全零；MC 26.3 表现为主菜单全景黑屏。最小复现是 `cube_test.exe --pbo2d` / `--pbo` 读回全 0。

定位过程（详情见 `mesa-debug/README.md`）：

- 描述符数据本身正确（`bda`/`range`/`ai_addr` 一致），Validation（含 sync + GPU-AV）无报错；
- zink 里 SSO 绘制在 `zink_draw.cpp` 直接 `CmdBindShadersEXT`，不建 pipeline（之前只搜 `*.c` 漏掉了这个 `.cpp`）；
- 绑定对象确实是 separable 编译产物；`ZINK_DEBUG=nopc` 或“internal shader 不做 separable 预编译”都能修复；
- 独立 Vulkan 复现（`mesa-debug/vk-repro/`，验证层零报错）最终证明：NVIDIA 驱动在 **SSO + descriptor buffer + `UNIFORM_TEXEL_BUFFER`** 组合下读出全零，普通 pipeline、UBO、常量 FS 都正常——根因在驱动，zink 只能规避。

修复（13）：在 **shobj + db** 下排除使用 `UNIFORM_TEXEL_BUFFER` binding 的 shader 的 SSO 路径：`gfx_shader_init_job()` 对这类 shader 跳过 separable 预编译（separable program 因此回退到完整程序路径），`zink_link_gfx_shader()` 也不给包含这类 shader 的 linked program 设置 `uses_shobj`。其它 shader 的 shobj + db 路径不受影响；应用 shader 若使用 buffer texture 也一并被保护。历史 workaround（`ZINK_DESCRIPTORS=lazy`、`ZINK_DEBUG=noshobj`、可选补丁 12）不再需要，仅作记录。

---

## 验证方法

| 项目 | 方法 |
|---|---|
| 全部补丁可应用 | 按上面的 16 个（4 前置 + 11 + 13）顺序 `git apply --check`；本系列已在 26.3.2 全流水线验证 |
| glthread 是否生效 | 对比 `MESA_GLTHREAD=0/1` 的 1% low 与平均帧；或看进程里是否有 `gl0` 线程 |
| 线程名 | `gl0` / `gdrv0` / `zfq0`（以及加载后的 `zcfq0`~`zcfq3`、`zcq0`） |
| no_error 是否有收益 | 同一场景 `MESA_NO_ERROR=1` 对比 CPU 占用；出现任何渲染异常先关掉再排查 |
| vsync 语义 | MC 内切 VSync 开/关：开 → FPS 上限为刷新率、无撕裂；关 → 不设上限、可能撕裂 |
| 构建是否干净 | `util/compiler.h` 的重复 include 是上游文件本身就有，与本系列无关 |

---

## 已知限制

- `01` 的大小核禁用条件（`nr_big_cpus < 5`）在 Windows 上不生效：`nr_big_cpus` 只在 Linux 拓扑里填，Windows 恒 0；
- `01` 不读 driconf 的 `mesa_glthread_app_profile`（DRI 会读），只认 `MESA_GLTHREAD` 环境变量与 CPU 门槛；
- `02` 的 driconf 半边只对编译期静态表生效（见上）；
- **多 surface 不同 swap interval 不支持**：zink 的 present mode 是 per-screen 全局的（`zink_kopper_set_swap_interval_all()`），`07` 的“上次 interval”缓存也是全局的。多个 EGL surface 设置不同 interval 会每帧来回切换 present mode，属于已知限制；
- `wgl_frame_latency` 对 zink 仍然无效（只有 winsys framebuffer 才 `set_latency`，zink 恒无），将来接 NV low latency / DXGI 控延迟得从这里入手；
- `map_client_pointer` 在 Windows 上不可达：`11` 已显式加 `!DETECT_OS_WINDOWS`，即使未来驱动暴露 `VK_EXT_map_memory_placed` 也不会启用（`zink_bo.c` 的回收路径在 Windows 是 `UNREACHABLE`）；
- `build.cmd`（MSVC）尚未加入本系列的 apply 列表；需要 MSVC 构建时同步追加。

---

## 已排查但不采用的项

记录在此避免重复劳动。

| 方向 | 结论 |
|---|---|
| MAILBOX present mode | 这里的“不采用”指**不要主动选 MAILBOX**：zink 原来硬编码 IMMEDIATE；SK 注入时已把 present mode 覆盖成 Mailbox，且 DXGI 交换链由 `nvoglv64!DrvPresentBuffers` 以 `FlipSequential` 创建，Vulkan 无法控制 swap effect。`07` 只在 `interval == 0` 且 IMMEDIATE 不可用时把 MAILBOX 当回退，不是默认行为 |
| 队列优先级 / 上下文优先级 | zink 队列固定请求 `0.0f`；`VK_EXT_global_priority` 在 26.3 只被 radv/asahi/lavapipe 使用，zink 未引用；WGL 也没有任何优先级扩展，应用侧无入口 |
| `GL_KHR_context_flush_control` | WGL 有枚举但 stw 未解析；单上下文应用收益为零 |
| buffer age / partial update / `swap_buffers_with_damage` | 只有 GLX/EGL 有暴露途径（`GLX_EXT_buffer_age`、`EGL_EXT_buffer_age`、`EGL_KHR_partial_update`），WGL 无对应扩展，接上也无人可查询 |
| `WGL_NV_DX_interop2` | mesa 完全未实现，且用途是 GL↔D3D 共享纹理，与 MC 无关 |
| `GL_EXT_memory_object_win32` / `GL_EXT_semaphore_win32` | 已完整支持：zink 的 `caps->memobj` 认 `VK_KHR_external_memory_win32`，句柄导入有 Windows 分支 |
| 单文件磁盘缓存（foz） | 上游 `disk_cache_os.c` 在 Windows 是 TODO；已有独立的 DB 后端补丁覆盖这条需求 |
| `u_queue` fence 快路径 | 撤回。Windows 在 `min-windows-version >= 8` 时走 FUTEX fence，已有原子快路径；改 STANDARD 分支无效 |
