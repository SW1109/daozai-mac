# 岛仔 macOS 版
#   make doctor        检查开发环境
#   make run           编译并直接运行（调试版，Ctrl+C 退出）
#   make selftest      自检：验证码、邮件、天气、歌词、播放器接口等
#   make install       打包并安装到「应用程序」，替换旧版本并启动
#   make uninstall     卸载（保留设置；./scripts/uninstall.sh --all 完全清除）
#   make signing-cert  生成本机签名证书（只需一次；之后重新安装不会丢系统权限）
#   make bundle        只打包 build/Daozai.app，不安装
#   make publish-code  第一次把代码推到 GitHub（REPO=用户名/仓库名）
#   make release       打包安装包 .dmg 和更新用 .zip（REPO=用户名/仓库名；PUBLISH=1 时用 gh 发布）
#   make export-cert   备份签名证书（换电脑后还能继续发布可自动更新的版本）
#   make adapter       编译播放器接口（run / bundle 会自动调用）
#   make core / test   编译 / 测试 Rust 逻辑核心（可选，需要 Rust）
#   make xcode         用 Xcode 打开工程

export MACOSX_DEPLOYMENT_TARGET := 14.0
RUST_LIB := core/target/release/libdaozai_core.a
RUST_ENV := $(if $(wildcard $(RUST_LIB)),DAOZAI_RUST=1,)
ADAPTER_ENV := DAOZAI_ADAPTER_DIR="$(CURDIR)/build/adapter"

.PHONY: doctor adapter core test build run selftest bundle release publish-code export-cert install uninstall signing-cert xcode clean

doctor:
	@./scripts/doctor.sh

# 编译失败不影响运行：岛仔会退回只支持「音乐」和 Spotify。
adapter:
	@./scripts/build-adapter.sh || echo "⚠︎ 播放器接口编译失败，将只支持「音乐」和 Spotify"

core:
	cd core && cargo build --release

test:
	cd core && cargo test

build:
	$(RUST_ENV) swift build

run: adapter build
	$(RUST_ENV) $(ADAPTER_ENV) swift run Daozai

selftest: adapter build
	$(RUST_ENV) $(ADAPTER_ENV) swift run Daozai --selftest

bundle:
	@./scripts/bundle.sh

release:
	@REPO=$(REPO) PUBLISH=$(PUBLISH) ./scripts/release.sh

publish-code:
	@REPO=$(REPO) ./scripts/publish-code.sh

export-cert:
	@./scripts/export-signing-cert.sh

install:
	@./scripts/install.sh

uninstall:
	@./scripts/uninstall.sh

signing-cert:
	@./scripts/make-signing-cert.sh

xcode:
	$(RUST_ENV) open Package.swift

clean:
	rm -rf .build build
	cd core && cargo clean 2>/dev/null || true
