#import "SkydiveBridge.h"
#include <math.h>

static bool UsableFormat(AVAudioFormat *format) {
    return format.channelCount > 0 && isfinite(format.sampleRate) && format.sampleRate > 0;
}

// Neither starting recognition nor appending a buffer has an NSError channel
// for synchronous Objective-C exceptions on a disappearing input route.
SFSpeechRecognitionTask *PlanRecognize(SFSpeechRecognizer *recognizer,
                                      SFSpeechAudioBufferRecognitionRequest *request,
                                      void (^handler)(SFSpeechRecognitionResult *, NSError *)) {
    @try {
        return [recognizer recognitionTaskWithRequest:request resultHandler:handler];
    } @catch (NSException *exception) {
        return nil;
    }
}

bool PlanFeedAudio(SFSpeechAudioBufferRecognitionRequest *request, AVAudioPCMBuffer *buffer) {
    @try {
        [request appendAudioPCMBuffer:buffer];
        return true;
    } @catch (NSException *exception) {
        return false;
    }
}

// Only called for a private engine with a successfully installed tap.
void PlanStopMicrophone(AVAudioEngine *engine) {
    @try {
        [engine stop];
    } @catch (NSException *exception) {
        // A media services reset can invalidate the audio graph mid-stop.
    }
    @try {
        [engine.inputNode removeTapOnBus:0];
    } @catch (NSException *exception) {
        // The caller discards the entire engine after this call.
    }
}

bool PlanStartMicrophone(AVAudioEngine *engine, AVAudioNodeTapBlock tap) {
    // Audio hardware may change after the format check. AVFAudio can raise
    // an Objective-C exception here, which cannot be caught in Swift.
    bool installed = false;
    @try {
        AVAudioInputNode *input = engine.inputNode;
        if (!UsableFormat([input inputFormatForBus:0]) ||
            !UsableFormat([input outputFormatForBus:0])) {
            return false;
        }
        [input installTapOnBus:0 bufferSize:1024 format:nil block:tap];
        installed = true;
        if ([engine startAndReturnError:NULL]) {
            return true;
        }
    } @catch (NSException *exception) {
        // Report an unavailable route to the UI without retaining audio details.
    }
    if (installed) {
        PlanStopMicrophone(engine);
    }
    return false;
}
