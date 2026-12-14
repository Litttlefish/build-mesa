# zink DB texel-buffer / shader-object 问题：结论

## 现象

zink 在 **descriptor buffer + shader object** 路径下，PBO 纹理上传（Mesa
`st_TexSubImage()` → `try_pbo_upload()`，RenderPearl 的 `copyBufferToTexture`
就是这条路）静默失效，纹理保持全零、无 GL 错误。

最小复现：`cube_test.exe --pbo2d`（2D）和 `--pbo`（cube），读回/采样全 0。

## 已排除

- 描述符数据本身正确：bind 日志显示 `bda`、`range`、`tbo_size` 非零且一致；
- `update_separable` 里 `ai_addr=0xcc40000`、`ai_range=16384` 与 bind 行一致；
- `glFinish()`、显式 `glPixelStorei(ROW_LENGTH/IMAGE_HEIGHT/ALIGNMENT)` 无影响；
- glthread 无关（`MESA_GLTHREAD=0` 同样失败）。

## 关键判别

| 配置 | 2D PBO | cube PBO |
|---|---|---|
| zink + `ZINK_DESCRIPTORS=db`（默认 auto） | 失败 | 失败 |
| zink + `ZINK_DESCRIPTORS=lazy` | **通过** | **通过** |
| zink + `ZINK_DESCRIPTORS=db` + `ZINK_DEBUG=noshobj` | **通过** | **通过** |
| NVIDIA 系统 GL | 通过 | 通过 |

`ZINK_DEBUG=noshobj` 会禁用 `EXT_shader_object`（`zink_screen.c:3017-3019`），
从而让 zink 走程序级描述符路径（`zink_descriptors_update_masked_buffer()`）而不是
shader-object 的 separable 路径（`update_separable()`）。后者才失败。

插桩日志里的直接证据：同一个 texel buffer 绑定，在 precompile/separable 布局里是
`binding=129`，在程序布局里是 `binding=128`，两套布局的 binding 编号与 offset 不一致。

## 结论与临时规避

- 这是 zink 在 **shader object + descriptor buffer** 组合下的描述符放置 bug，
  与我们的 11 个补丁、与 MC 都无关；
- 游戏里规避（任选其一）：
  - `ZINK_DEBUG=noshobj`：保留 descriptor buffer，只关掉 shader object（推荐先用这个）；
  - `ZINK_DESCRIPTORS=lazy`：回到传统描述符；
- 长期应提交 Mesa issue（见 `mesa-issue.md`，需补充 shobj 判别证据）。

## 目录里的其他文件

- `optional-12-zink-db-disable-shobj.patch`：可选 workaround，让 db 模式下自动关闭 shobj（`ZINK_SHOBJ_DB=1` 回退）；按当前决定**不进入正式系列**，需要时再打；
- `experiment-no-binding-offsets.patch`：对照实验（`ZINK_NO_BINDING_OFFSETS=1` 时所有 descriptor 用原始 binding 号），实测 2D/cube 都仍然失败，已排除“编号打包”假设。

