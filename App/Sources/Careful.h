#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs [block]. Apple's audio engine ends the whole app with an Objective-C exception for things that can happen in the
/// middle of a call (a phone call takes the sound, headphones are pulled out): caught here, and given back as its text
/// (nil: all went well).
NSString *_Nullable TSCareful(void (NS_NOESCAPE ^block)(void));

NS_ASSUME_NONNULL_END
