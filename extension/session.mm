#include "session.h"

#import <AVFAudio/AVFAudio.h>

namespace nf {

bool use_voice_session(bool on) {
	AVAudioSession *session = [AVAudioSession sharedInstance];
	if (on)
		return [session setCategory:AVAudioSessionCategoryPlayAndRecord
						withOptions:AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetoothA2DP | AVAudioSessionCategoryOptionAllowAirPlay
							  error:nil];
	return [session setCategory:AVAudioSessionCategoryAmbient withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
}

}
