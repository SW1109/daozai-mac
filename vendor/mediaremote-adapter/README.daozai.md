# mediaremote-adapter（第三方，BSD 3-Clause）

来源：https://github.com/ungive/mediaremote-adapter （master，2026-11-27 同步）

只保留编译需要的 `bin/`、`include/`、`src/` 和 `LICENSE`，源码未做修改。
岛仔不用 CMake 编译它，而是用 `scripts/build-adapter.sh` 直接调用系统自带的 clang，只装 Command Line Tools 也能编译。

更新方法：用上游同名目录覆盖这里的 `bin/`、`include/`、`src/`，再运行 `make adapter`。
