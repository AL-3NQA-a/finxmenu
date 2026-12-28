# Makefile for FinxMenu - iOS Jailbreak Tweak
# Compatible with Theos build system for ARM64

TARGET := iphone:clang:latest:14.0
ARCHS = arm64

# Include Theos makefile
include $(THEOS)/makefiles/common.mk

# Bundle name
BUNDLE_NAME = FinxMenu
BUNDLE_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

# Tweak files
FinxMenu_FILES = Tweak.xm GameBridge.mm
FinxMenu_PRIVATE_HEADERS = FinxOffsets.h GameBridge.h
FinxMenu_FRAMEWORKS = UIKit QuartzCore Security

# Compiler flags
ADDITIONAL_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
LDFLAGS = -Wl,-dead_strip

# Include bundle targets
INCLUDE_BUNDLE = yes

# Include Theos bundle makefile
include $(THEOS_MAKE_PATH)/bundle.mk

# Create deb package after build
after-all:
	@cd $(THEOS)/bin && ./nic.pl -n "FinxMenu" -p "com.finx.menu" -t "tweak" -i "/Library/MobileSubstrate/DynamicLibraries/FinxMenu.dylib" -d "/var/lib/dpkg/info" -s "Finx Menu" -v "1.0" -u "Finx"

# Clean additional files
internal-clean::
	-rm -rf $(THEOS_APP_DIR)/FinxMenu.ipa
