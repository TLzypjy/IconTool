ARCHS = arm64 arm64e
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = IconToolPrefs

IconToolPrefs_FILES = IconToolPrefsRootListController.m ITPrefsManager.m ITFolderDetailVC.m ITIconStateManager.m ITSnapshots.m
IconToolPrefs_CFLAGS = -fobjc-arc -Oz
IconToolPrefs_LDFLAGS = -Wl,-undefined,dynamic_lookup -Wl,-dead_strip
IconToolPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
