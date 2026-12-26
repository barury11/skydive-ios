#include <stdbool.h>
#include <stdint.h>

// Fixed app choices only, served by the current paired screenshot loop.
uint64_t skydive_launch_begin(uint32_t target);
int32_t skydive_launch_poll(uint64_t request, bool clear);
bool skydive_launch_available(void);
int32_t skydive_launch_ms(uint64_t request, bool service);

#ifdef __OBJC__
#import <AVFAudio/AVFAudio.h>
#import <Speech/Speech.h>
NS_ASSUME_NONNULL_BEGIN
bool PlanStartMicrophone(AVAudioEngine *engine, AVAudioNodeTapBlock tap);
void PlanStopMicrophone(AVAudioEngine *engine);
SFSpeechRecognitionTask * _Nullable PlanRecognize(
    SFSpeechRecognizer *recognizer, SFSpeechAudioBufferRecognitionRequest *request,
    void (^handler)(SFSpeechRecognitionResult * _Nullable, NSError * _Nullable));
bool PlanFeedAudio(SFSpeechAudioBufferRecognitionRequest *request, AVAudioPCMBuffer *buffer);
NS_ASSUME_NONNULL_END
#endif
#include "LocalLlama.h"
