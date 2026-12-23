#pragma once

namespace nf {

#ifdef IOS_ENABLED
bool use_voice_session(bool on);
#else
inline bool use_voice_session(bool) { return true; }
#endif

}
