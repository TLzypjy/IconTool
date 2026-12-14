export THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64 arm64e
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ITFolderScale
ITFolderScale_FILES = ITFolderScale.x prefs/ITSnapshots.m
ITFolderScale_CFLAGS = -fobjc-arc -DIT_TIMER_ONLY=1
ITFolderScale_LDFLAGS = -Wl,-dead_strip
ITFolderScale_FRAMEWORKS = UIKit QuartzCore
include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
