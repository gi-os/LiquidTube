TARGET := iphone:clang:latest:15.0
ARCHS := arm64
INSTALL_TARGET_PROCESSES = YouTube

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LiquidTube
LiquidTube_FILES = Shorts.x Bar.x Header.x Watch.x Sideload.x Debug.x
LiquidTube_CFLAGS = -fobjc-arc
LiquidTube_FRAMEWORKS = UIKit Security Network

include $(THEOS_MAKE_PATH)/tweak.mk
