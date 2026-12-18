# VoidLink-VLA V2 本地 macOS 编译脚本
# 用法：
#   git clone --depth 1 --single-branch -b vla https://github.com/fightinggg/VoidLink-VLA.git
#   cd VoidLink-VLA
#   make
#
# 需要：macOS 15.6+（推荐 26.x）+ Xcode 26（含 iOS 26 SDK），首次运行会拉取 git submodules。
# 只想查看环境自检：make doctor

SHELL := /bin/bash
.PHONY: all doctor check-xcode deps archive package clean profile test

SCHEME       := VoidLink
PROJECT      := VoidLink.xcodeproj
CONFIGURATION:= Debug
BUILD_DIR    := build
ARCHIVE_PATH := $(BUILD_DIR)/VoidLink.xcarchive
APP_PATH     := $(ARCHIVE_PATH)/Products/Applications/VoidLink.app
DIST_DIR     := dist
IPA_NAME     := VoidLink-VLA-V2.ipa
IPA_PATH     := $(DIST_DIR)/$(IPA_NAME)
PROFILE_SRC  := VoidLink/VLA-Profiles/Yasuo-VLA-iphone.bin

# 自动优先使用 /Applications/Xcode.app，即使系统 xcode-select 指向 CommandLineTools 也能编译
XCODE_APP := $(firstword $(wildcard /Applications/Xcode_26*.app) $(wildcard /Applications/Xcode.app) $(wildcard /Applications/Xcode*.app))
ifneq ($(XCODE_APP),)
export DEVELOPER_DIR := $(XCODE_APP)/Contents/Developer
endif

all: check-xcode deps archive package profile
	@echo ""
	@echo "=============================================="
	@echo "  编译完成！"
	@echo "  IPA: $(IPA_PATH)"
	@echo "  键位档案: $(DIST_DIR)/Yasuo-VLA-iphone.bin"
	@echo "=============================================="

doctor: check-xcode

check-xcode:
	@echo "==> [自检 1/6] macOS 系统版本"
	@sw_vers
	@echo ""
	@echo "==> [自检 2/6] 芯片与机型"
	@echo "架构: $$(uname -m)   机型: $$(sysctl -n hw.model 2>/dev/null || echo 未知)"
	@if command -v sysctl >/dev/null 2>&1 && sysctl -n machdep.cpu.brand_string >/dev/null 2>&1; then \
		echo "CPU:  $$(sysctl -n machdep.cpu.brand_string)"; \
	fi
	@echo ""
	@echo "==> [自检 3/6] 磁盘剩余空间"
	@df -h / | awk 'NR==1 || NR==2'
	@echo ""
	@echo "==> [自检 4/6] 已安装的 Xcode / 当前 xcode-select"
	@ACTIVE=$$(xcode-select -p 2>/dev/null || true); \
	echo "xcode-select -p : $$ACTIVE"; \
	FOUND=0; \
	for app in /Applications/Xcode*.app; do \
		if [ -d "$$app" ]; then echo "发现 Xcode      : $$app"; FOUND=1; fi; \
	done; \
	if [ "$$FOUND" = "0" ]; then echo "发现 Xcode      : 无（/Applications 下没有 Xcode*.app）"; fi
	@echo ""
	@echo "==> [自检 5/6] 系统版本建议"
	@VER=$$(sw_vers -productVersion); \
	MAJ=$${VER%%.*}; MIN=$$(echo "$$VER" | cut -d. -f2); MIN=$${MIN:-0}; \
	OK_156=0; \
	if [ "$$MAJ" -gt 15 ] 2>/dev/null; then OK_156=1; \
	elif [ "$$MAJ" = "15" ] && [ "$$MIN" -ge 6 ] 2>/dev/null; then OK_156=1; fi; \
	if [ "$$MAJ" -ge 26 ] 2>/dev/null; then \
		if [ "$$MAJ" -gt 26 ] || [ "$$MIN" -ge 2 ]; then \
			echo "结论：macOS $$VER 可直接安装最新 Xcode 26.6，无需升级系统。"; \
		else \
			echo "结论：macOS $$VER 满足 Xcode 26 要求（15.6+），可安装 Xcode 26.2+；最新 26.6 需要 macOS 26.2+，可选升级。"; \
		fi; \
	elif [ "$$OK_156" = "1" ]; then \
		echo "结论：macOS $$VER 满足 Xcode 26 最低要求（15.6+），可安装 Xcode 26.2，不必升级系统。"; \
	else \
		echo "结论：macOS $$VER 低于 15.6，必须升级 macOS 后才能安装 Xcode 26。"; \
	fi
	@echo ""
	@echo "==> [自检 6/6] Xcode 与 iOS SDK"
	@if ! xcodebuild -version >/dev/null 2>&1; then \
		echo ""; \
		echo "错误：当前没有可用的完整 Xcode（只有 Command Line Tools 不能编译 iOS App）。"; \
		echo "解决办法（二选一）："; \
		echo "  1. 已安装 Xcode：运行 sudo xcode-select -s /Applications/Xcode.app"; \
		echo "  2. 未安装 Xcode：从 App Store 安装 Xcode 26（若系统为 15.6~26.1，可从 developer.apple.com 下载 Xcode 26.2）"; \
		echo "     安装后执行：sudo xcodebuild -license accept && xcodebuild -runFirstLaunch"; \
		echo "  3. 若 Xcode 提示 iOS 平台未安装：执行 sudo xcodebuild -downloadPlatform iOS"; \
		echo "然后重新运行 make。"; \
		echo ""; \
		exit 1; \
	fi
	@echo "DEVELOPER_DIR=$${DEVELOPER_DIR:-$$(xcode-select -p)}"
	@xcodebuild -version
	@echo "可用 iOS SDK:"; xcodebuild -showsdks 2>/dev/null | grep -E "iphoneos" || echo "  （未发现 iphoneos SDK）"
	@SDK_VER=$$(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || echo 0); \
	MAJOR=$${SDK_VER%%.*}; \
	echo "iOS SDK 版本: $$SDK_VER"; \
	if [ "$$MAJOR" -lt 26 ] 2>/dev/null; then \
		echo ""; \
		echo "错误：当前 iOS SDK 版本是 $$SDK_VER（对应 Xcode 16.x），本工程必须使用 Xcode 26 / iOS 26 SDK。"; \
		echo "      下载 iOS 18.x Simulator 没有用，它不会提供 iOS 26 SDK。"; \
		echo "解决步骤："; \
		echo "  1. 系统设置 -> 通用 -> 软件更新，把 macOS 升级到 15.6 或更新（推荐 macOS 26 Tahoe）"; \
		echo "  2. 升级后从 App Store 安装 Xcode 26（若停在 15.6~26.1 可到 developer.apple.com 下载 Xcode 26.2）"; \
		echo "  3. 执行 sudo xcode-select -s /Applications/Xcode.app && sudo xcodebuild -license accept"; \
		echo "  4. 重新运行 make doctor && make"; \
		exit 1; \
	fi
	@xcodebuild -runFirstLaunch >/dev/null 2>&1 || true
	@echo ""
	@echo "==> 环境自检通过"

deps:
	@echo "==> 拉取 git 子模块（浅克隆加速）"
	git submodule update --init --recursive --depth 1 || git submodule update --init --recursive

archive: deps
	@echo "==> xcodebuild archive（不签名 Debug 包）"
	mkdir -p $(BUILD_DIR)
	rm -rf $(ARCHIVE_PATH)
	xcodebuild -verbose \
		-project $(PROJECT) \
		-scheme $(SCHEME) \
		-sdk iphoneos \
		-configuration $(CONFIGURATION) \
		archive -archivePath "$$PWD/$(ARCHIVE_PATH)" \
		CODE_SIGN_IDENTITY="" \
		CODE_SIGNING_REQUIRED="NO" \
		CODE_SIGN_ENTITLEMENTS="" \
		CODE_SIGNING_ALLOWED="NO"

package: archive
	@echo "==> 打包 IPA"
	@test -d "$(APP_PATH)" || { echo "错误：未找到 $(APP_PATH)"; exit 1; }
	rm -rf $(BUILD_DIR)/IPA $(DIST_DIR)
	mkdir -p $(BUILD_DIR)/IPA/Payload $(DIST_DIR)
	cp -R "$(APP_PATH)" "$(BUILD_DIR)/IPA/Payload/VoidLink.app"
	cd $(BUILD_DIR)/IPA && zip -qry "../../$(IPA_PATH)" Payload
	@ls -lh "$(IPA_PATH)"

profile: package
	@echo "==> 复制亚索键位档案"
	cp "$(PROFILE_SRC)" "$(DIST_DIR)/Yasuo-VLA-iphone.bin"
	@ls -lh "$(DIST_DIR)/Yasuo-VLA-iphone.bin"

test:
	@echo "==> 运行 Lua/Swift 核心单元测试（可选）"
	swift test

clean:
	rm -rf $(BUILD_DIR) $(DIST_DIR) .build
