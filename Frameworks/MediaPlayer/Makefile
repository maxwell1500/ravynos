MK_WERROR = no
FRAMEWORK = MediaPlayer
# Apple's compatibility version. dyld refuses to load a framework for a binary
# that recorded a higher one, so it must be at least what stock apps expect.
FMWK_COMPAT_VERSION = 1.0.0
FMWK_VERSION = A

SRCS = MediaPlayer.c \
	MediaPlayerClasses.m

CFLAGS = -fobjc-arc -I${ROOT_SOURCE_DIR}/Frameworks/Foundation/Headers -I${.CURDIR} -I${RAVYN_SDKROOT}/System/Library/Frameworks/CoreFoundation.framework/Headers -I${RAVYN_SDKROOT}/usr/include -I${ROOT_SOURCE_DIR}/Frameworks
LDFLAGS = -F${RAVYN_SDKROOT}/System/Library/Frameworks -framework Foundation -Wl,-framework,CoreFoundation -lSystem

# The in-repo SDK is an install product, not a source tree. Copy the bundle
# into every SDK that is configured; the empty-string guard keeps a manual
# build with no RAVYN_* variable set from trying to install into the host's
# /System/Library/Frameworks.
fmwk-install-hook:
.for dir in ${RAVYN_SDKROOT} ${SYSROOT_DIR} ${RAVYN_REPO_SDKROOT}
	@if [ -n "${dir}" ]; then \
		mkdir -p "${dir}/System/Library/Frameworks" && \
		cp -Rfp ${.OBJDIR}/${FRAMEWORK}.framework "${dir}/System/Library/Frameworks/"; \
	fi
.endfor

.include <rvn.framework.mk>
