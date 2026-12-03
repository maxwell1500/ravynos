/* Copyright (c) 2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSGeometry.h>
#import <Foundation/NSRange.h>
#import <Foundation/NSObject.h>

@class NSAttributedString, NSEvent, NSView;

/* The modern text-input contract (10.5+).  Gecko's TextInputHandler is
 * written against this protocol; without it, key events are interpreted by
 * NSResponder -interpretKeyEvents: and delivered to -insertText: on a view
 * that does not implement it, so nothing is ever inserted. */
@protocol NSTextInputClient <NSObject>

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange;
- (void)doCommandBySelector:(SEL)selector;
- (void)setMarkedText:(id)string selectedRange:(NSRange)selectedRange replacementRange:(NSRange)replacementRange;
- (void)unmarkText;

- (NSRange)selectedRange;
- (NSRange)markedRange;
- (BOOL)hasMarkedText;

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actualRange;
- (NSArray *)validAttributesForMarkedText;
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange;
- (NSUInteger)characterIndexForPoint:(NSPoint)point;

@end

@interface NSTextInputContext : NSObject {
    id _client;
}

+ (NSTextInputContext *)currentInputContext;

- initWithClient:(id)client;

- (id)client;

/* Drives the client's key bindings and text insertion for a key event.
 * Returns YES when the event was consumed. */
- (BOOL)handleEvent:(NSEvent *)event;

/* Modern callers (Firefox on focus loss) discard pending IME composition
 * through this; without it the message is fatal -- "unrecognized selector
 * sent to instance ... (no message forward handler is installed)". */
- (void)discardMarkedText;
- (void)activate;
- (void)deactivate;
- (void)invalidateCharacterCoordinates;

@end
