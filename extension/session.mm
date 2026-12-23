#include "session.h"

#import <AVFAudio/AVFAudio.h>
#import <UIKit/UIKit.h>

namespace nf {

static void interrupt(AVAudioSession *session, AVAudioSessionInterruptionType type) {
	[[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification
														object:session
													  userInfo:@{ AVAudioSessionInterruptionTypeKey : @(type) }];
}

bool use_voice_session(bool on) {
	AVAudioSession *session = [AVAudioSession sharedInstance];
	interrupt(session, AVAudioSessionInterruptionTypeBegan);
	BOOL changed;
	if (on)
		changed = [session setCategory:AVAudioSessionCategoryPlayAndRecord
						   withOptions:AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetoothA2DP | AVAudioSessionCategoryOptionAllowAirPlay
								 error:nil];
	else
		changed = [session setCategory:AVAudioSessionCategoryAmbient withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
	if (on || [UIApplication sharedApplication].applicationState != UIApplicationStateBackground) {
		[session setActive:YES error:nil];
		interrupt(session, AVAudioSessionInterruptionTypeEnded);
	}
	return changed;
}

}
