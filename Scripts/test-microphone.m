// Simulate a route disappearing while AVFAudio installs the tap or starts.
// No real audio session, recording or permission request in CI.
#import "SkydiveBridge.h"
#include <assert.h>
#include <stdio.h>

@interface TestAudio : NSObject
@property int failure;
@property int taps;
@property int stops;
@end

@implementation TestAudio
- (void)appendAudioPCMBuffer:(AVAudioPCMBuffer *)buffer {
    if (self.failure) [NSException raise:NSInvalidArgumentException format:@"changed audio format"];
}
- (id)recognitionTaskWithRequest:(id)request resultHandler:(id)handler {
    if (self.failure) [NSException raise:NSInvalidArgumentException format:@"speech unavailable"];
    return self;
}
- (id)inputNode { return self; }
- (id)inputFormatForBus:(AVAudioNodeBus)bus { return self; }
- (id)outputFormatForBus:(AVAudioNodeBus)bus { return self; }
- (AVAudioChannelCount)channelCount { return self.failure == 1 ? 0 : 1; }
- (double)sampleRate { return self.failure == 2 ? 0 : 48000; }
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)size
                 format:(AVAudioFormat *)format block:(AVAudioNodeTapBlock)tap {
    assert(format == nil && tap != nil && self.taps == 0);
    if (self.failure == 3) [NSException raise:NSInvalidArgumentException format:@"route changed"];
    self.taps++;
}
- (BOOL)startAndReturnError:(NSError **)error {
    if (self.failure == 4) [NSException raise:NSInvalidArgumentException format:@"no route"];
    return self.failure != 5;
}
- (void)stop { self.stops++; }
- (void)removeTapOnBus:(AVAudioNodeBus)bus { self.taps--; }
@end

int main(void) {
    @autoreleasepool {
        for (int failure = 0; failure <= 5; failure++) {
            TestAudio *fake = [TestAudio new];
            fake.failure = failure;
            SFSpeechAudioBufferRecognitionRequest *request = (id)fake;
            assert(PlanFeedAudio(request,(id)fake) == (failure == 0));
            SFSpeechRecognitionTask *recognition = PlanRecognize((id)fake,request,
                ^(SFSpeechRecognitionResult *result, NSError *error) {});
            assert((recognition != nil) == (failure == 0));
            AVAudioEngine *engine = (AVAudioEngine *)(id)fake;
            bool running = PlanStartMicrophone(engine, ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {});
            assert(running == (failure == 0));
            if (running) PlanStopMicrophone(engine);
            assert(fake.taps == 0);
            assert(fake.stops == (failure == 0 || failure >= 4 ? 1 : 0));
        }
        puts("Microphone startup, route change and cleanup checks passed");
    }
    return 0;
}
