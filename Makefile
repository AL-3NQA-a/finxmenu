TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FinxMenu
FinxMenu_FILES = Tweak.xm GameBridge.mm
FinxMenu_FRAMEWORKS = UIKit QuartzCore Security
FinxMenu_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
FinxMenu_CCFLAGS = -std=c++17 -fobjc-arc -Wno-deprecated-declarations
FinxMenu_FILES = Tweak.xm GameBridge.mm MemoryReading.mm

include $(THEOS)/makefiles/tweak.mk
