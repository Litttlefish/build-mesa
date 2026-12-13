# Mesa Windows (zink) 补丁系列

面向 `build-mesa` 这类 Windows 静态 zink 构建，共九个补丁。

- `01`、`02` 是 zink 性能/功能补丁，**必须按顺序应用**（`02` 依赖 `01` 引入的 include）；
- `03`–`06` 是相互独立的缺陷修复，不依赖前两个，可任意顺序应用；
- `07` 依赖 `01`（改同一个文件但不同区域），须在 `01` 之后应用；`09` 依赖 `01`/`02`/`07`（共用 `stw_context.c` 与扩展字符串），须排在它们之后；`08` 独立。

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
```

`02` 依赖 `01`：它复用了 `01` 已经在 `stw_context.c` 里引入的 `util/u_debug.h`。单独应用 `02` 会因为 `debug_get_bool_option` 未声明而编译失败。如果只需要 `no_error`、不需要 glthread，用 `mesa-no-error/stw-no-error.patch`（自带 include）。

> 早期提供的 `03-uqueue-fence-fastpath.patch` 已撤回：`futex.h` 在 `min-windows-version >= 8` 时把 Windows 归入 `UTIL_FUTEX_SUPPORTED`，u_queue 走的是 **FUTEX** fence，其 `_util_queue_fence_wait` 本来就有原子快路径；那份补丁改的是 `UTIL_QUEUE_FENCE_STANDARD` 分支，在你的构建里是死代码。

---

## 01-glthread-wgl.patch

**改的文件**：`stw_context.c`、`stw_context.h`、`stw_framebuffer.c`、`stw_device.c`、`glthread.h`

**根因修复**：WGL 前端从未设置 `pipe_frontend_screen::set_background_context`。glthread 的 worker 线程启动时会调用 `st_set_background_context()`，而 release 构建里 `assert` 被编译掉，于是走成一次空指针调用，表现为 `c0000005 @ RIP=0`。本次补齐这个回调。

**接线**：在 `stw_create_context_attribs()` 末尾调用 `_mesa_glthread_init()`。默认开启，优先级与 DRI 前端一致：

1. CPU 少于 4 核、或有大小核且大核少于 5 个时关闭；
2. `MESA_GLTHREAD` 环境变量一旦设置则覆盖上面两条（`MESA_GLTHREAD=0` 可关闭）。

**同步点**：`stw_destroy_context`、`stw_make_current`、`DrvSwapBuffers`、`DrvSetPixelFormat`、`stw_framebuffer_create`。判定原则：凡是应用线程必须看到 GL 已执行完、或者 worker 可能仍在读写旧资源的位置。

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

开启后 Mesa 跳过每次调用后的错误检查，CPU 受限场景可以省几个百分点。代价是 `glGetError` 不再报告真实错误，所以**调试期不要开**，确认功能正常后再用于性能测试。

---

## 03-wgl-kopper-loader-info.patch

**改的文件**：`stw_st.c`

`stw_st_framebuffer_validate_locked()` 里的 `struct kopper_loader_info loader_info;` 是未初始化的栈变量，`stw_st_fill_private_loader_data()` 只写了 surface 字段和 `has_alpha`。结果 zink 读到的 `present_opaque`、`initial_swap_interval`、`compression` 都是栈垃圾：

- `zink_kopper.c:316` 用 `present_opaque` 选 `compositeAlpha` → **每次启动随机**；
- `zink_kopper.c:148` 用 `initial_swap_interval` 选 present mode → 一旦接入 swap interval 就会变成"随机 vsync"。

修复：结构体零初始化，`present_opaque = true`（默认 WGL 帧缓冲不透明），`initial_swap_interval = stw_dev->swap_interval`。

---

## 04-util-barrier-serial.patch

**改的文件**：`u_thread.c`

Windows 上没有 `HAVE_PTHREAD`，`util_barrier_wait()` 走 `u_thread.c` 的 condvar 回退实现，而它**对所有 waiter 都返回 true**。`u_queue.c:529-535` 的 `util_queue_finish_execute()` 据此在每个 worker 上调用 `util_barrier_destroy()`，即多个线程同时销毁同一个栈对象（`mtx_destroy`/`cnd_destroy` 重复执行），属于未定义行为。

修复：只让最后一个 waiter 返回 true，与 `pthread_barrier_wait()` 的 `PTHREAD_BARRIER_SERIAL_THREAD` 语义一致。

触发面窄（需要销毁带 >1 线程的 util_queue，例如退出时销毁 zink 的编译队列），但属于确定性 UB。

---

## 05-util-futex-timeout.patch

**改的文件**：`futex.c`

Windows 分支的 `futex_wait()` 把剩余超时按 `(sec 差)*1000 + (nsec 差)/1e6` 直接赋给 `DWORD`：

- deadline 已过时差值为负 → 转成 `0xFFFFFFFF`，恰好是 `INFINITE` → **有限超时变成无限等待**；
- 亚毫秒剩余被截断成 0 → 提前超时。

修复：先算 `int64_t rel_ns`；`<= 0` 时按 futex 语义直接返回 `ETIMEDOUT`（除非值已变），否则毫秒向上取整并 clamp 在 `INFINITE` 以下。调用路径包括 `util_queue_fence_wait_timeout()`（zink 的 `zink_fence.c:122`）。

---

## 06-zink-cache-key-build-id.patch

**改的文件**：`zink_screen.c`

zink 的磁盘缓存 key 只在 `#if HAVE_BUILD_ID` 时哈希驱动 build id，而 `HAVE_BUILD_ID` 依赖 `dl_iterate_phdr`，Windows 为 0 → **重编 zink（换 codegen 相关补丁）后 key 不变，旧 SPIR-V / pipeline 缓存继续命中**，测试会被旧产物污染。

修复：`#else` 分支改用 Windows 已实现的 `disk_cache_get_function_identifier()`（`disk_cache_os.c:46-78`，按模块文件时间哈希）。

---

## 07-zink-vblank-present.patch

**改的文件**：`p_defines.h`、`zink_kopper.c`、`zink_kopper.h`、`zink_context.c`、`stw_ext_swapinterval.c`、`stw_framebuffer.c`（须在 `01` 之后应用）

把 Windows 上硬编码的 `VK_PRESENT_MODE_IMMEDIATE_KHR` 换成跟随应用的 present mode，并关掉 zink 路径上基于 `Sleep()` 的假 vsync：

1. 新增 `PIPE_CONTEXT_PARAM_SWAP_INTERVAL`；`wglSwapIntervalEXT()` 除记录 `stw_dev->swap_interval` 外，经当前上下文的 `pipe_context::set_context_param` 把值转发给驱动；
2. zink 侧 `zink_kopper_set_swap_interval_all()` 遍历 `screen->dts`，对每个 displaytarget 重算 present mode；已有交换链由 `zink_kopper_present()` 末尾的 `present_mode != scci.presentMode` 检查自动重建；
3. Windows 的映射与其它平台一致：`interval == 0` → IMMEDIATE（不可用则 MAILBOX，再退 FIFO）；`interval > 0` → FIFO；**`interval == -1`（adaptive vsync，`WGL_EXT_swap_control_tear`）→ `FIFO_RELAXED`**（不可用则 IMMEDIATE），并在扩展字符串里 advertise `WGL_EXT_swap_control_tear`；
4. `stw_framebuffer_swap_locked()` 对 zink 不再调用 `wait_swap_interval()`（真 vblank 由驱动负责）；
5. 应用在创建交换链之前调用 `wglSwapIntervalEXT()` 的情况由 `03` 填入的 `initial_swap_interval` 覆盖；没有当前上下文时设置也不会丢。

行为：vsync 跟随应用。关掉时可能撕裂、帧率不设上限；开启时对齐 vblank，延迟约 +1 帧（FIFO + DWM）；adaptive（-1）在准时帧上对齐 vblank、迟到帧允许撕裂。有 SK 注入时 SK 会覆盖成 mailbox，此时本补丁主要收益是去掉多余的 Sleep。

---

## 08-util-thread-names.patch

**改的文件**：`u_thread.c`

`u_thread_setname()` 整段在 `#if defined(HAVE_PTHREAD)` 里，Windows 上落到 `(void)name;`，所以 mesa 创建的所有线程（`gl`、`zfq` 等 util_queue 线程）都没有名字，调试器和 ETW 里只能看到模块 + 偏移。

修复：加 `#elif DETECT_OS_WINDOWS` 分支，`MultiByteToWideChar` 转宽字符后调 `SetThreadDescription(GetCurrentThread(), ...)`（Win10 1607+；构建已定义 `_WIN32_WINNT=0x0A00`，mingw 头里有声明）。

另外把 `util_queue_init()` 拼进去的 `<process>:` 前缀去掉：`u_queue.h` 的 `name[14]` 是为 Linux 15 字节 comm 限制设计的（13 字符 + 2 位线程号），进程名过长时会被截断——例如 `gdrv` 队列在 javaw 下会拼成 `javaw.ex:gdrv0`。`SetThreadDescription` 没有长度限制，所以 Windows 分支取最后一个 `:` 之后的部分，最终名字是干净的 `gdrv0`、`gl0`、`zfq0`、`zcfq0`…。

---

## 09-wgl-no-error-attribute.patch

**改的文件**：`stw_context.c`、`stw_context.h`、`stw_ext_context.c`、`stw_ext_extensionsstring.c`、`egl_wgl.c`（依赖 `01`/`02`/`07`）

把 `GL_KHR_no_error` 的 **WGL/EGL 属性通道**补上，与 `MESA_NO_ERROR` 环境变量并存：

1. `stw_ext_context.c` 解析 `WGL_CONTEXT_OPENGL_NO_ERROR_ARB`（`wglext.h:76`，`0x31B3`）；
2. `stw_create_context_attribs()` 增加 `bool no_error` 参数，`02` 的判定变成 `no_error || MESA_NO_ERROR || mesa_no_error`；三个调用点全部更新：`stw_context.c`（DrvCreateContext）、`stw_ext_context.c`（wglCreateContextAttribsARB）、`egl_wgl.c`（EGL 的 WGL 驱动，传 `_EGLContext::NoError`，对应 `EGL_CONTEXT_OPENGL_NO_ERROR_KHR`）；
3. 扩展字符串 advertise `WGL_ARB_create_context_no_error`，GLFW 的 `GLFW_CONTEXT_NO_ERROR` 之类才能走到这条路径。

---

## 验证方法

| 项目 | 方法 |
|---|---|
| glthread 是否生效 | 对比 `MESA_GLTHREAD=0/1` 的 1% low 与平均帧；或看进程里是否多出 worker 线程 |
| no_error 是否有收益 | 同一场景 `MESA_NO_ERROR=1` 对比 CPU 占用；出现任何渲染异常先关掉再排查 |
| 构建是否干净 | 两个 patch 都可 `git apply --check`；`util/compiler.h` 的重复 include 是上游文件本身就有，与这两个补丁无关 |

---

## 已排查但不采用的项

记录在此避免重复劳动。

| 方向 | 结论 |
|---|---|
| MAILBOX present mode | zink 的 Windows 分支被上游硬编码为 `VK_PRESENT_MODE_IMMEDIATE_KHR`（注释写着 "not hooked up yet"）。但 SK 注入时已经把 present mode 覆盖成 Mailbox，且 DXGI 交换链由 `nvoglv64!DrvPresentBuffers` 以 `FlipSequential` 创建，Vulkan 无法控制 swap effect |
| 队列优先级 / 上下文优先级 | zink 队列固定请求 `0.0f`；`VK_EXT_global_priority` 在 26.3 只被 radv/asahi/lavapipe 使用，zink 未引用；WGL 也没有任何优先级扩展，应用侧无入口 |
| `GL_KHR_context_flush_control` | WGL 有枚举但 stw 未解析；单上下文应用收益为零 |
| buffer age / partial update / `swap_buffers_with_damage` | 只有 GLX/EGL 有暴露途径（`GLX_EXT_buffer_age`、`EGL_EXT_buffer_age`、`EGL_KHR_partial_update`），WGL 无对应扩展，接上也无人可查询 |
| `WGL_NV_DX_interop2` | mesa 完全未实现，且用途是 GL↔D3D 共享纹理，与 MC 无关 |
| `GL_EXT_memory_object_win32` / `GL_EXT_semaphore_win32` | 已完整支持：zink 的 `caps->memobj` 认 `VK_KHR_external_memory_win32`，句柄导入有 Windows 分支 |
| 单文件磁盘缓存（foz） | 上游 `disk_cache_os.c` 在 Windows 是 TODO；已有独立的 DB 后端补丁覆盖这条需求 |
| `u_queue` fence 快路径 | 撤回。Windows 在 `min-windows-version >= 8` 时走 FUTEX fence，已有原子快路径；改 STANDARD 分支无效 |
