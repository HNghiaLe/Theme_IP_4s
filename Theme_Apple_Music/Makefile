ARCHS = armv7
TARGET = iphone:clang:10.3:6.0
THEOS_PACKAGE_COMPRESS = gzip
_THEOS_PLATFORM_DPKG_DEB_COMPRESSION = gzip

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LockMusicCard18
LockMusicCard18_FILES = Tweak.xm
LockMusicCard18_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
LockMusicCard18_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore Accelerate MediaPlayer

include $(THEOS_MAKE_PATH)/tweak.mk
