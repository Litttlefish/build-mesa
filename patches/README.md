# Mesa Windows (zink) 补丁系列

面向 `build-mesa` 这类 Windows 静态 zink 构建，共两个补丁，**必须按顺序应用**。

```bat
cd mesa-26.3.x
git -C . apply -p1 <path>\01-glthread-wgl.patch
git -C . apply -p1 <path>\02-stw-no-error.patch
```

`02` 依赖 `01`：它复用了 `01` 已经在 `stw_context.c` 里引入的 `util/u_debug.h`。单独应用 `02` 会因为 `debug_get_bool_option` 未声明而编译失败。如果只需要 `no_error`、不需要 glthread，用 `mesa-no-error/stw-no-error.patch`（自带 include）。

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
