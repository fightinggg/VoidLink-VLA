# VoidLink-VLA V2 本地 macOS 编译脚本
# 用法：
#   git clone --depth 1 --single-branch -b vla https://github.com/fightinggg/VoidLink-VLA.git
#   cd VoidLink-VLA
#   make
#
# 需要：macOS + Xcode 26（含 iOS 26 SDK），首次运行会拉取 git submodules。

SHELL := /bin/bash

# 自动优先使用 /Applications/Xcode.app，即使系统 xcode-select 指向 CommandLineTools 也能编译
XCODE_APP := $(if $(wildcard /Applications/Xcode.app),/Applications/Xcode.app,$(firstword $(wildcard /Applications/Xcode*.app)))
ifneq ($(XCODE_APP),)
export DEVELOPER_DIR := $(XCODE_APP)/Contents/Developer
endif
.PHONY: all check-xcode deps archive package clean profile test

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

all: check-xcode deps archive package profile
	@echo ""
	@echo "=============================================="
	@echo "  编译完成！"
	@echo "  IPA: $(IPA_PATH)"
	@echo "  键位档案: $(DIST_DIR)/Yasuo-VLA-iphone.bin"
	@echo "=============================================="

check-xcode:
	@echo "==> 检查 Xcode 环境"
	@if ! xcodebuild -version >/dev/null 2>&1; then \
		echo ""; \
		echo "错误：当前没有可用的完整 Xcode（只有 Command Line Tools 不能编译 iOS App）。"; \
		echo "解决办法（二选一）："; \
		echo "  1. 已安装 Xcode：运行 sudo xcode-select -s /Applications/Xcode.app"; \
		echo "  2. 未安装 Xcode：从 App Store 安装 Xcode 26，首次打开同意协议并等待组件安装完成"; \
		echo "     安装后执行：sudo xcodebuild -license accept && xcodebuild -runFirstLaunch"; \
		echo "然后重新运行 make。"; \
		echo ""; \
		exit 1; \
	fi
	@echo "DEVELOPER_DIR=$${DEVELOPER_DIR:-$$(xcode-select -p)}"
	@xcodebuild -version
	@echo "==> 可用 SDK:"; xcodebuild -showsdks | grep iphoneos || true
	@SDK_VER=$$(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || echo 0); \
	MAJOR=$${SDK_VER%%.*}; \
	if [ "$$MAJOR" -lt 26 ] 2>/dev/null; then \
		echo "警告：当前 iOS SDK 版本为 $$SDK_VER，本工程上游需要 iOS 26 SDK（Xcode 26）。"; \
		echo "      如果编译报 sharesBackground / VTLowLatencyFrameInterpolationConfiguration 找不到，请升级到 Xcode 26。"; \
	fi
	@xcodebuild -runFirstLaunch >/dev/null 2>&1 || true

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
		-destination "generic/platform=iOS" \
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
