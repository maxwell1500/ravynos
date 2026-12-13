/* CoreServices compatibility entry points used by prebuilt applications.
 *
 * The Carbon memory-manager pair is real (it is just a double indirection);
 * the catalog and keyboard-layout calls have no backing store here and answer
 * "not found" / "not implemented" while still existing as symbols, which is
 * what dyld's two-level bind needs.  CoreServices is where a stock binary
 * records these, even though they originated in CarbonCore.
 */
#include <MacTypes.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dirent.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef char **Handle;
typedef int16_t OSErr;

OSErr PtrToHand(const void *srcPtr, Handle *dstHndl, Size size)
{
	char **handle;
	void *data;

	if (dstHndl == NULL || (srcPtr == NULL && size != 0))
		return -50;	/* paramErr */
	data = malloc(size ? size : 1);
	handle = malloc(sizeof(*handle));
	if (data == NULL || handle == NULL) {
		free(data);
		free(handle);
		return -108;	/* memFullErr */
	}
	if (size != 0)
		memcpy(data, srcPtr, size);
	*handle = data;
	*dstHndl = handle;
	return 0;
}

void DisposeHandle(Handle h)
{
	if (h == NULL)
		return;
	free(*h);
	free(h);
}

Size GetAliasSizeFromPtr(const void *alias)
{
	const uint8_t *p;
	uint16_t beSize, beVer, leVer;

	if (alias == NULL)
		return 0;
	p = (const uint8_t *)alias;
	beSize = (uint16_t)(((uint16_t)p[4] << 8) | p[5]);
	beVer = (uint16_t)(((uint16_t)p[6] << 8) | p[7]);
	leVer = (uint16_t)(((uint16_t)p[7] << 8) | p[6]);
	if (beVer == 2 || beVer == 3)
		return (Size)beSize;
	if (leVer == 2 || leVer == 3)
		return (Size)(((uint16_t)p[5] << 8) | p[4]);
	return (beSize >= 6) ? (Size)beSize : 0;
}

#pragma pack(push, 2)
typedef struct {
	uint8_t opaque[80];
} RavynFSRef;

typedef struct {
	uint16_t highSeconds;
	uint32_t lowSeconds;
	int16_t fraction;
} RavynUTCDateTime;

typedef struct {
	uint16_t length;
	uint16_t unicode[255];
} RavynHFSUniStr255;

typedef struct {
	uint32_t userID;
	uint32_t groupID;
	uint8_t reserved1;
	uint8_t userAccess;
	uint16_t mode;
	void *fileSec;
} RavynFSPermissionInfo;

typedef struct {
	uint16_t nodeFlags;
	int16_t volume;
	uint32_t parentDirID;
	uint32_t nodeID;
	uint8_t sharingFlags;
	uint8_t userPrivileges;
	uint8_t reserved1;
	uint8_t reserved2;
	RavynUTCDateTime createDate;
	RavynUTCDateTime contentModDate;
	RavynUTCDateTime attributeModDate;
	RavynUTCDateTime accessDate;
	RavynUTCDateTime backupDate;
	RavynFSPermissionInfo permissions;
	uint8_t finderInfo[16];
	uint8_t extFinderInfo[16];
	uint64_t dataLogicalSize;
	uint64_t dataPhysicalSize;
	uint64_t rsrcLogicalSize;
	uint64_t rsrcPhysicalSize;
	uint32_t valence;
	uint32_t textEncodingHint;
} RavynFSCatalogInfo;
#pragma pack(pop)

static void
unix_time_to_utc(time_t t, RavynUTCDateTime *out)
{
	/* Seconds between 1904-01-01 and 1970-01-01. */
	uint64_t mac_sec = (t >= 0) ? ((uint64_t)t + 2082844800ULL) : 2082844800ULL;
	out->highSeconds = (uint16_t)(mac_sec >> 32);
	out->lowSeconds = (uint32_t)(mac_sec & 0xFFFFFFFFu);
	out->fraction = 0;
}

static void
fill_hfs_unistr(const char *utf8, RavynHFSUniStr255 *out)
{
	size_t i, len;
	memset(out, 0, sizeof(*out));
	if (utf8 == NULL || utf8[0] == '\0')
		return;
	CFStringRef cfStr = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
	if (cfStr != NULL) {
		CFIndex n = CFStringGetLength(cfStr);
		if (n > 255)
			n = 255;
		if (n > 0)
			CFStringGetCharacters(cfStr, CFRangeMake(0, n), out->unicode);
		out->length = (uint16_t)n;
		CFRelease(cfStr);
		return;
	}
	len = strlen(utf8);
	if (len > 255)
		len = 255;
	for (i = 0; i < len; i++)
		out->unicode[i] = (uint8_t)utf8[i];
	out->length = (uint16_t)len;
}

OSErr FSGetCatalogInfo(const void *ref, uint32_t bitmap, void *catalogInfo,
    void *outName, void *fsSpec, void *parentRef)
{
	const RavynFSRef *fsRef = (const RavynFSRef *)ref;
	const char *path;
	struct stat st;
	const char *slash;
	char parentPath[80];
	(void)fsSpec;

	if (fsRef == NULL)
		return -50; /* paramErr */
	path = (const char *)fsRef->opaque;
	if (memchr(path, '\0', sizeof(fsRef->opaque)) == NULL || path[0] == '\0')
		return -50;
	if (stat(path, &st) != 0)
		return -43; /* fnfErr */

	if (catalogInfo != NULL) {
		RavynFSCatalogInfo *info = (RavynFSCatalogInfo *)catalogInfo;
		memset(info, 0, sizeof(*info));

		if (bitmap & 0x0002u) { /* kFSCatInfoNodeFlags */
			if (S_ISDIR(st.st_mode))
				info->nodeFlags |= 0x0010u; /* kFSNodeIsDirectoryMask */
			if (access(path, W_OK) != 0)
				info->nodeFlags |= 0x0001u; /* kFSNodeLockedMask */
		}
		if (bitmap & 0x0004u) /* kFSCatInfoVolume */
			info->volume = 1;
		if (bitmap & 0x0010u) /* kFSCatInfoNodeID */
			info->nodeID = (uint32_t)st.st_ino;
		if (bitmap & 0x0020u) /* kFSCatInfoCreateDate */
			unix_time_to_utc(st.st_birthtimespec.tv_sec, &info->createDate);
		if (bitmap & 0x0040u) /* kFSCatInfoContentMod */
			unix_time_to_utc(st.st_mtimespec.tv_sec, &info->contentModDate);
		if (bitmap & 0x0080u) /* kFSCatInfoAttrMod */
			unix_time_to_utc(st.st_ctimespec.tv_sec, &info->attributeModDate);
		if (bitmap & 0x0100u) /* kFSCatInfoAccessDate */
			unix_time_to_utc(st.st_atimespec.tv_sec, &info->accessDate);
		if (bitmap & 0x0400u) { /* kFSCatInfoPermissions */
			uint8_t ua = 0;
			info->permissions.userID = st.st_uid;
			info->permissions.groupID = st.st_gid;
			info->permissions.mode = st.st_mode;
			if (access(path, R_OK) == 0) ua |= 0x04u;
			if (access(path, W_OK) == 0) ua |= 0x02u;
			if (access(path, X_OK) == 0) ua |= 0x01u;
			info->permissions.userAccess = ua;
		}
		if (bitmap & 0x4000u) { /* kFSCatInfoDataSizes */
			if (S_ISREG(st.st_mode)) {
				info->dataLogicalSize = (uint64_t)st.st_size;
				info->dataPhysicalSize = (uint64_t)st.st_blocks * 512ULL;
			}
		}
		if ((bitmap & 0x2000u) && S_ISDIR(st.st_mode)) { /* kFSCatInfoValence */
			DIR *dir = opendir(path);
			uint32_t count = 0;
			if (dir != NULL) {
				struct dirent *ent;
				while ((ent = readdir(dir)) != NULL) {
					if (strcmp(ent->d_name, ".") != 0 && strcmp(ent->d_name, "..") != 0)
						count++;
				}
				closedir(dir);
			}
			info->valence = count;
		}
		if (bitmap & 0x0001u) /* kFSCatInfoTextEncoding */
			info->textEncodingHint = 0x08000100u; /* kCFStringEncodingUTF8 */
	}

	slash = strrchr(path, '/');
	if (outName != NULL) {
		const char *base = slash ? (slash[1] ? slash + 1 : "/") : path;
		fill_hfs_unistr(base, (RavynHFSUniStr255 *)outName);
	}
	if (parentRef != NULL || (catalogInfo != NULL && (bitmap & 0x0008u))) {
		struct stat pst;
		if (slash == NULL || slash == path) {
			snprintf(parentPath, sizeof(parentPath), "/");
		} else {
			size_t plen = (size_t)(slash - path);
			if (plen >= sizeof(parentPath))
				plen = sizeof(parentPath) - 1;
			memcpy(parentPath, path, plen);
			parentPath[plen] = '\0';
		}
		if (catalogInfo != NULL && (bitmap & 0x0008u) && stat(parentPath, &pst) == 0)
			((RavynFSCatalogInfo *)catalogInfo)->parentDirID = (uint32_t)pst.st_ino;
		if (parentRef != NULL) {
			RavynFSRef *pref = (RavynFSRef *)parentRef;
			memset(pref, 0, sizeof(*pref));
			strlcpy((char *)pref->opaque, parentPath, sizeof(pref->opaque));
		}
	}

	return 0; /* noErr */
}

typedef struct {
	uint32_t keyboardTypeFirst;
	uint32_t keyboardTypeLast;
	uint32_t keyModifiersToTableNumOffset;
	uint32_t keyToCharTableIndexOffset;
	uint32_t keyStateRecordsIndexOffset;
	uint32_t keyStateTerminatorsOffset;
	uint32_t keySequenceDataIndexOffset;
} RavynUCKeyboardTypeHeader;

typedef struct {
	uint16_t keyLayoutHeaderFormat;
	uint16_t keyLayoutDataVersion;
	uint32_t keyLayoutFeatureInfoOffset;
	uint32_t keyboardTypeCount;
	RavynUCKeyboardTypeHeader keyboardTypeList[1];
} RavynUCKeyboardLayout;

typedef struct {
	uint16_t keyModifiersToTableNumFormat;
	uint16_t defaultTableNum;
	uint32_t modifiersCount;
	uint8_t tableNum[1];
} RavynUCKeyModifiersToTableNum;

typedef struct {
	uint16_t keyToCharTableIndexFormat;
	uint16_t keyToCharTableSize;
	uint32_t keyToCharTableCount;
	uint32_t keyToCharTableOffsets[1];
} RavynUCKeyToCharTableIndex;

typedef struct {
	uint16_t keyStateRecordsIndexFormat;
	uint16_t keyStateRecordCount;
	uint32_t keyStateRecordOffsets[1];
} RavynUCKeyStateRecordsIndex;

typedef struct {
	uint16_t stateZeroCharData;
	uint16_t stateZeroNextState;
	uint16_t stateEntryCount;
	uint16_t stateEntryFormat;
	uint32_t stateEntryData[1];
} RavynUCKeyStateRecord;

typedef struct {
	uint16_t curState;
	uint16_t charData;
} RavynUCKeyStateEntryTerminal;

typedef struct {
	uint16_t curStateStart;
	uint8_t curStateRange;
	uint8_t deltaMultiplier;
	uint16_t charData;
	uint16_t nextState;
} RavynUCKeyStateEntryRange;

typedef struct {
	uint16_t keyStateTerminatorsFormat;
	uint16_t keyStateTerminatorCount;
	uint16_t keyStateTerminators[1];
} RavynUCKeyStateTerminators;

typedef struct {
	uint16_t keySequenceDataIndexFormat;
	uint16_t charSequenceCount;
	uint16_t charSequenceOffsets[1];
} RavynUCKeySequenceDataIndex;

static UniCharCount
ravyn_uc_emit_char_seq(const uint8_t *base, uint32_t seqIndexOffset,
    uint16_t charSeq, UniCharCount maxStringLength, UniChar *unicodeString,
    UniCharCount pos)
{
	if (charSeq == 0xFFFE || charSeq == 0xFFFF)
		return pos;

	if ((charSeq & 0xC000u) == 0x8000u && seqIndexOffset != 0) {
		const RavynUCKeySequenceDataIndex *seqIdx =
		    (const RavynUCKeySequenceDataIndex *)(base + seqIndexOffset);
		uint16_t idx = charSeq & 0x3FFFu;
		if (seqIdx->keySequenceDataIndexFormat == 0x7001 &&
		    idx < seqIdx->charSequenceCount) {
			uint16_t start = seqIdx->charSequenceOffsets[idx];
			uint16_t end = seqIdx->charSequenceOffsets[idx + 1];
			if (end >= start) {
				const UniChar *src =
				    (const UniChar *)((const uint8_t *)seqIdx + start);
				UniCharCount n = (UniCharCount)((end - start) / sizeof(UniChar));
				for (UniCharCount i = 0; i < n; i++) {
					if (unicodeString != NULL && pos < maxStringLength)
						unicodeString[pos++] = src[i];
				}
				return pos;
			}
		}
	}

	if (unicodeString != NULL && pos < maxStringLength)
		unicodeString[pos++] = (UniChar)charSeq;
	return pos;
}

OSStatus UCKeyTranslate(const void *keyLayout, uint16_t keyCode,
    uint16_t keyAction, uint32_t modifierKeyState, uint32_t keyboardType,
    OptionBits options, uint32_t *deadKeyState, UniCharCount maxStringLength,
    UniCharCount *actualStringLength, UniChar *unicodeString)
{
	const uint8_t *base = (const uint8_t *)keyLayout;
	const RavynUCKeyboardLayout *layout = (const RavynUCKeyboardLayout *)keyLayout;
	const RavynUCKeyboardTypeHeader *hdr;
	const RavynUCKeyModifiersToTableNum *modTbl;
	const RavynUCKeyToCharTableIndex *charIdx;
	const uint16_t *table;
	uint32_t modIdx;
	uint32_t tableNum;
	uint16_t entry;
	UniCharCount outLen = 0;
	uint32_t state = (deadKeyState != NULL) ? *deadKeyState : 0;

	(void)keyAction;
	if (actualStringLength != NULL)
		*actualStringLength = 0;
	if (layout == NULL || layout->keyLayoutHeaderFormat != 0x1002 ||
	    layout->keyboardTypeCount == 0)
		return -50;

	hdr = &layout->keyboardTypeList[0];
	for (uint32_t i = 0; i < layout->keyboardTypeCount; i++) {
		const RavynUCKeyboardTypeHeader *cand = &layout->keyboardTypeList[i];
		if (keyboardType >= cand->keyboardTypeFirst &&
		    keyboardType <= cand->keyboardTypeLast) {
			hdr = cand;
			break;
		}
	}

	if (hdr->keyModifiersToTableNumOffset == 0 ||
	    hdr->keyToCharTableIndexOffset == 0)
		return -50;

	modTbl = (const RavynUCKeyModifiersToTableNum *)(base +
	    hdr->keyModifiersToTableNumOffset);
	charIdx = (const RavynUCKeyToCharTableIndex *)(base +
	    hdr->keyToCharTableIndexOffset);
	if (modTbl->keyModifiersToTableNumFormat != 0x3001 ||
	    charIdx->keyToCharTableIndexFormat != 0x4001)
		return -50;

	if (keyCode >= charIdx->keyToCharTableSize ||
	    charIdx->keyToCharTableCount == 0)
		return -50;

	modIdx = modifierKeyState & 0xFFu;
	tableNum = (modIdx < modTbl->modifiersCount) ?
	    modTbl->tableNum[modIdx] : modTbl->defaultTableNum;
	if (tableNum >= charIdx->keyToCharTableCount)
		tableNum = 0;

	table = (const uint16_t *)(base + charIdx->keyToCharTableOffsets[tableNum]);
	entry = table[keyCode];

	if ((entry & 0xC000u) == 0x4000u && hdr->keyStateRecordsIndexOffset != 0) {
		const RavynUCKeyStateRecordsIndex *recIdx =
		    (const RavynUCKeyStateRecordsIndex *)(base +
		    hdr->keyStateRecordsIndexOffset);
		uint16_t recNo = entry & 0x3FFFu;
		if (recIdx->keyStateRecordsIndexFormat == 0x5001 &&
		    recNo < recIdx->keyStateRecordCount) {
			const RavynUCKeyStateRecord *rec =
			    (const RavynUCKeyStateRecord *)(base +
			    recIdx->keyStateRecordOffsets[recNo]);
			if (state == 0 || (options & 1u)) {
				outLen = ravyn_uc_emit_char_seq(base,
				    hdr->keySequenceDataIndexOffset,
				    rec->stateZeroCharData, maxStringLength,
				    unicodeString, outLen);
				if (deadKeyState != NULL && !(options & 1u))
					*deadKeyState = rec->stateZeroNextState;
			} else {
				uint16_t matchedChar = 0xFFFF;
				uint16_t nextState = 0;
				int matched = 0;
				if (rec->stateEntryFormat == 1) {
					const RavynUCKeyStateEntryTerminal *entries =
					    (const RavynUCKeyStateEntryTerminal *)rec->stateEntryData;
					for (uint16_t j = 0; j < rec->stateEntryCount; j++) {
						if (entries[j].curState == state) {
							matchedChar = entries[j].charData;
							matched = 1;
							break;
						}
					}
				} else if (rec->stateEntryFormat == 2) {
					const RavynUCKeyStateEntryRange *entries =
					    (const RavynUCKeyStateEntryRange *)rec->stateEntryData;
					for (uint16_t j = 0; j < rec->stateEntryCount; j++) {
						uint16_t start = entries[j].curStateStart;
						uint16_t end = start + entries[j].curStateRange;
						if (state >= start && state <= end) {
							uint16_t d = (uint16_t)(state - start) *
							    entries[j].deltaMultiplier;
							matchedChar = entries[j].charData;
							if (matchedChar < 0xFFFE)
								matchedChar += d;
							nextState = entries[j].nextState;
							if (nextState != 0)
								nextState += d;
							matched = 1;
							break;
						}
					}
				}
				if (matched) {
					outLen = ravyn_uc_emit_char_seq(base,
					    hdr->keySequenceDataIndexOffset,
					    matchedChar, maxStringLength,
					    unicodeString, outLen);
					if (deadKeyState != NULL)
						*deadKeyState = nextState;
				} else {
					if (hdr->keyStateTerminatorsOffset != 0) {
						const RavynUCKeyStateTerminators *term =
						    (const RavynUCKeyStateTerminators *)(base +
						    hdr->keyStateTerminatorsOffset);
						if (term->keyStateTerminatorsFormat == 0x6001 &&
						    state >= 1 &&
						    state <= term->keyStateTerminatorCount) {
							outLen = ravyn_uc_emit_char_seq(base,
							    hdr->keySequenceDataIndexOffset,
							    term->keyStateTerminators[state - 1],
							    maxStringLength, unicodeString, outLen);
						}
					}
					outLen = ravyn_uc_emit_char_seq(base,
					    hdr->keySequenceDataIndexOffset,
					    rec->stateZeroCharData, maxStringLength,
					    unicodeString, outLen);
					if (deadKeyState != NULL)
						*deadKeyState = rec->stateZeroNextState;
				}
			}
			if (actualStringLength != NULL)
				*actualStringLength = outLen;
			return 0;
		}
	}

	if (state != 0 && entry != 0xFFFE && entry != 0xFFFF &&
	    hdr->keyStateTerminatorsOffset != 0 && !(options & 1u)) {
		const RavynUCKeyStateTerminators *term =
		    (const RavynUCKeyStateTerminators *)(base +
		    hdr->keyStateTerminatorsOffset);
		if (term->keyStateTerminatorsFormat == 0x6001 &&
		    state >= 1 && state <= term->keyStateTerminatorCount) {
			outLen = ravyn_uc_emit_char_seq(base,
			    hdr->keySequenceDataIndexOffset,
			    term->keyStateTerminators[state - 1],
			    maxStringLength, unicodeString, outLen);
		}
		if (deadKeyState != NULL)
			*deadKeyState = 0;
	} else if (deadKeyState != NULL && entry != 0xFFFE && entry != 0xFFFF &&
	    !(options & 1u)) {
		*deadKeyState = 0;
	}

	outLen = ravyn_uc_emit_char_seq(base, hdr->keySequenceDataIndexOffset,
	    entry, maxStringLength, unicodeString, outLen);
	if (actualStringLength != NULL)
		*actualStringLength = outLen;
	return 0;
}

CFStringRef UTTypeCopyDescription(CFStringRef identifier)
{
	static const struct {
		const char *uti;
		const char *desc;
	} table[] = {
		{ "public.item", "Item" },
		{ "public.content", "Document Content" },
		{ "public.data", "Data" },
		{ "public.directory", "Folder" },
		{ "public.folder", "Folder" },
		{ "public.plain-text", "Plain Text Document" },
		{ "public.utf8-plain-text", "Plain Text Document" },
		{ "public.html", "HTML Document" },
		{ "public.xml", "XML Document" },
		{ "public.json", "JSON Document" },
		{ "public.png", "PNG Image" },
		{ "public.jpeg", "JPEG Image" },
		{ "public.gif", "GIF Image" },
		{ "public.tiff", "TIFF Image" },
		{ "public.svg-image", "SVG Image" },
		{ "com.adobe.pdf", "PDF Document" },
		{ "com.apple.application-bundle", "Application" },
		{ "public.archive", "Archive" },
		{ "public.executable", "Executable" }
	};
	char buf[256];

	if (identifier == NULL)
		return NULL;
	if (CFStringGetCString(identifier, buf, sizeof(buf), kCFStringEncodingUTF8)) {
		for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
			if (strcmp(buf, table[i].uti) == 0)
				return CFStringCreateWithCString(kCFAllocatorDefault,
				    table[i].desc, kCFStringEncodingUTF8);
		}
		const char *dot = strrchr(buf, '.');
		if (dot && dot[1])
			return CFStringCreateWithCString(kCFAllocatorDefault,
			    dot + 1, kCFStringEncodingUTF8);
	}
	return CFStringCreateCopy(kCFAllocatorDefault, identifier);
}

void *MDItemCreate(CFAllocatorRef allocator, CFStringRef path)
{
	(void)allocator; (void)path;
	return NULL;		/* Spotlight metadata is not indexed */
}
