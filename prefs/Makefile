ARCHS = arm64
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = IconToolPrefs

IconToolPrefs_FILES = IconToolPrefsRootListController.m
IconToolPrefs_EXTRA_FRAMEWORKS = Preferences
IconToolPrefs_CFLAGS = -fobjc-arc
IconToolPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
