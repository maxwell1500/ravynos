/*
 * MediaPlayer -- ravynOS MediaPlayer property constants.
 */
#include "CoreFoundation.h"

#define MP_EXPORT __attribute__((visibility("default")))

CFStringRef MPMediaItemPropertyTitle MP_EXPORT = NULL;
CFStringRef MPMediaItemPropertyArtist MP_EXPORT = NULL;
CFStringRef MPMediaItemPropertyAlbumTitle MP_EXPORT = NULL;
CFStringRef MPMediaItemPropertyPlaybackDuration MP_EXPORT = NULL;
CFStringRef MPMediaItemPropertyArtwork MP_EXPORT = NULL;
CFStringRef MPNowPlayingInfoPropertyElapsedPlaybackTime MP_EXPORT = NULL;
CFStringRef MPNowPlayingInfoPropertyPlaybackRate MP_EXPORT = NULL;

__attribute__((constructor))
static void
mp_init_constants(void)
{
	struct {
		CFStringRef *slot;
		const char *text;
	} table[] = {
		{ &MPMediaItemPropertyTitle, "title" },
		{ &MPMediaItemPropertyArtist, "artist" },
		{ &MPMediaItemPropertyAlbumTitle, "albumTitle" },
		{ &MPMediaItemPropertyPlaybackDuration, "playbackDuration" },
		{ &MPMediaItemPropertyArtwork, "artwork" },
		{ &MPNowPlayingInfoPropertyElapsedPlaybackTime, "MPNowPlayingInfoPropertyElapsedPlaybackTime" },
		{ &MPNowPlayingInfoPropertyPlaybackRate, "MPNowPlayingInfoPropertyPlaybackRate" },
	};
	for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
		if (*table[i].slot == NULL) {
			*table[i].slot = CFStringCreateWithCString(kCFAllocatorDefault,
			    table[i].text, kCFStringEncodingUTF8);
		}
	}
}
