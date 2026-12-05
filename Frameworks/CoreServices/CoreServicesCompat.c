/* CoreServices compatibility entry points used by prebuilt applications.
 *
 * The Carbon memory-manager pair is real (it is just a double indirection);
 * the catalog and keyboard-layout calls have no backing store here and answer
 * "not found" / "not implemented" while still existing as symbols, which is
 * what dyld's two-level bind needs.  CoreServices is where a stock binary
 * records these, even though they originated in CarbonCore.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>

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
	(void)alias;
	return 0;
}

OSErr FSGetCatalogInfo(const void *ref, uint32_t bitmap, void *catalogInfo,
    void *volume, void *parentRef, void *spec)
{
	(void)ref; (void)bitmap; (void)catalogInfo; (void)volume;
	(void)parentRef; (void)spec;
	return -43;		/* fnfErr: no catalog */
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
	(void)identifier;
	return NULL;		/* no localized type database */
}

void *MDItemCreate(CFAllocatorRef allocator, CFStringRef path)
{
	(void)allocator; (void)path;
	return NULL;		/* Spotlight metadata is not indexed */
}
