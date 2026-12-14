#include "AudioBridge.h"
#include <AudioToolbox/AudioToolbox.h>
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreAudio/HostTime.h>
#include <ltc.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define PC_QUEUE_SIZE 512
struct PCInput {
    AudioUnit unit;
    AudioBufferList *buffers;
    UInt32 channelCount, channel, capacity;
    double sampleRate;
    LTCDecoder *decoder;
    ltc_off_t position;
    PCFrame queue[PC_QUEUE_SIZE];
    _Atomic uint32_t head, tail, overruns, peakBits;
    _Atomic double lastBufferTime;
    _Atomic int32_t error;
};

double pc_host_seconds(void) { return AudioConvertHostTimeToNanos(AudioGetCurrentHostTime()) / 1e9; }
PCInput *pc_input_create(void) {
    PCInput *input = calloc(1, sizeof(PCInput));
    if (input) {
        atomic_init(&input->head, 0); atomic_init(&input->tail, 0);
        atomic_init(&input->lastBufferTime, 0);
        atomic_init(&input->overruns, 0); atomic_init(&input->peakBits, 0); atomic_init(&input->error, 0);
    }
    return input;
}

int pc_input_prepare_decoder(PCInput *input, double sampleRate, double fps) {
    if (!input || input->unit || sampleRate < 8000 || fps < 1) return 0;
    if (input->decoder) ltc_decoder_free(input->decoder);
    input->decoder = ltc_decoder_create((int)round(sampleRate / fps), 64);
    input->sampleRate = sampleRate;
    input->position = 0;
    atomic_store(&input->head, 0); atomic_store(&input->tail, 0);
    atomic_store(&input->lastBufferTime, 0);
    atomic_store(&input->overruns, 0); atomic_store(&input->error, 0); atomic_store(&input->peakBits, 0);
    return input->decoder != NULL;
}

void pc_input_feed(PCInput *input, float *samples, size_t count) {
    if (!input || !input->decoder || !samples || !count) return;
    float peak = 0;
    for (size_t i = 0; i < count; i++) { float a = fabsf(samples[i]); if (a > peak) peak = a; }
    uint32_t bits; memcpy(&bits, &peak, sizeof(bits)); atomic_store_explicit(&input->peakBits, bits, memory_order_relaxed);
    ltc_decoder_write_float(input->decoder, samples, count, input->position);
    input->position += count;
    LTCFrameExt decoded;
    const double now = pc_host_seconds();
    atomic_store_explicit(&input->lastBufferTime, now, memory_order_relaxed);
    while (ltc_decoder_read(input->decoder, &decoded)) {
        SMPTETimecode tc; ltc_frame_to_time(&tc, &decoded.ltc, 0);
        // Reject malformed BCD before converting it into plausible-looking fields.
        if (decoded.ltc.frame_units > 9 || decoded.ltc.secs_units > 9 || decoded.ltc.mins_units > 9 || decoded.ltc.hours_units > 9) continue;
        uint32_t head = atomic_load_explicit(&input->head, memory_order_relaxed);
        uint32_t tail = atomic_load_explicit(&input->tail, memory_order_acquire);
        if (head - tail >= PC_QUEUE_SIZE) { atomic_fetch_add(&input->overruns, 1); continue; }
        PCFrame frame = {tc.hours, tc.mins, tc.secs, tc.frame, decoded.ltc.dfbit, decoded.reverse,
            now - fmax(0, (double)(input->position - decoded.off_end - 1)) / input->sampleRate,
            input->sampleRate / (double)(decoded.off_end - decoded.off_start + 1),
            decoded.off_start, decoded.off_end, input->sampleRate};
        input->queue[head % PC_QUEUE_SIZE] = frame;
        atomic_store_explicit(&input->head, head + 1, memory_order_release);
    }
}

static OSStatus pc_render(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time,
                          UInt32 bus, UInt32 count, AudioBufferList *unused) {
    PCInput *input = context;
    if (count > input->capacity) { atomic_store(&input->error, kAudioUnitErr_TooManyFramesToProcess); return noErr; }
    for (UInt32 c = 0; c < input->channelCount; c++) input->buffers->mBuffers[c].mDataByteSize = count * sizeof(float);
    OSStatus status = AudioUnitRender(input->unit, flags, time, 1, count, input->buffers);
    if (status != noErr) { atomic_store(&input->error, status); return noErr; }
    pc_input_feed(input, input->buffers->mBuffers[input->channel].mData, count);
    return noErr;
}

void pc_input_stop(PCInput *input) {
    if (!input) return;
    if (input->unit) {
        AudioOutputUnitStop(input->unit);
        AudioUnitUninitialize(input->unit);
        AudioComponentInstanceDispose(input->unit);
        input->unit = NULL;
    }
    if (input->buffers) {
        for (UInt32 i = 0; i < input->channelCount; i++) free(input->buffers->mBuffers[i].mData);
        free(input->buffers); input->buffers = NULL;
    }
    if (input->decoder) { ltc_decoder_free(input->decoder); input->decoder = NULL; }
    atomic_store(&input->peakBits, 0);
}
void pc_input_destroy(PCInput *input) { if (input) { pc_input_stop(input); free(input); } }

int32_t pc_input_start(PCInput *input, uint32_t device, uint32_t channel, double fps) {
    if (!input) return kAudio_ParamError;
    pc_input_stop(input);
    OSStatus status;
    AudioObjectPropertyAddress address = {kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    status = AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &size);
    if (status != noErr) return status;
    AudioBufferList *layout = malloc(size);
    if (!layout) return kAudio_MemFullError;
    status = AudioObjectGetPropertyData(device, &address, 0, NULL, &size, layout);
    input->channelCount = 0;
    if (status == noErr) for (UInt32 i = 0; i < layout->mNumberBuffers; i++) input->channelCount += layout->mBuffers[i].mNumberChannels;
    free(layout);
    if (status != noErr) return status;
    if (channel >= input->channelCount) return kAudio_ParamError;
    input->channel = channel;
    address.mSelector = kAudioDevicePropertyNominalSampleRate; address.mScope = kAudioObjectPropertyScopeGlobal;
    Float64 rate = 0; size = sizeof(rate);
    status = AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &rate);
    if (status != noErr) return status;
    if (!pc_input_prepare_decoder(input, rate, fps)) return kAudio_MemFullError;
    AudioComponentDescription description = {kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0};
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    if (!component) { pc_input_stop(input); return kAudio_ParamError; }
#define PC_CHECK(call) do { status = (call); if (status != noErr) goto fail; } while (0)
    PC_CHECK(AudioComponentInstanceNew(component, &input->unit));
    UInt32 enabled = 1, disabled = 0;
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enabled, sizeof(enabled)));
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disabled, sizeof(disabled)));
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, sizeof(device)));
    AudioStreamBasicDescription format = {0};
    format.mSampleRate = rate; format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    format.mBytesPerPacket = sizeof(float); format.mFramesPerPacket = 1; format.mBytesPerFrame = sizeof(float);
    format.mChannelsPerFrame = input->channelCount; format.mBitsPerChannel = 32;
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format, sizeof(format)));
    input->capacity = 16384;
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &input->capacity, sizeof(input->capacity)));
    input->buffers = calloc(1, offsetof(AudioBufferList, mBuffers) + input->channelCount * sizeof(AudioBuffer));
    if (!input->buffers) { status = kAudio_MemFullError; goto fail; }
    input->buffers->mNumberBuffers = input->channelCount;
    for (UInt32 i = 0; i < input->channelCount; i++) {
        input->buffers->mBuffers[i].mNumberChannels = 1;
        input->buffers->mBuffers[i].mDataByteSize = input->capacity * sizeof(float);
        input->buffers->mBuffers[i].mData = calloc(input->capacity, sizeof(float));
        if (!input->buffers->mBuffers[i].mData) { status = kAudio_MemFullError; goto fail; }
    }
    UInt32 allocate = 0;
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioUnitProperty_ShouldAllocateBuffer, kAudioUnitScope_Output, 1, &allocate, sizeof(allocate)));
    AURenderCallbackStruct callback = {pc_render, input};
    PC_CHECK(AudioUnitSetProperty(input->unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback, sizeof(callback)));
    PC_CHECK(AudioUnitInitialize(input->unit));
    PC_CHECK(AudioOutputUnitStart(input->unit));
    return noErr;
fail:
    pc_input_stop(input); return status;
#undef PC_CHECK
}

int pc_input_read(PCInput *input, PCFrame *frame) {
    uint32_t tail = atomic_load_explicit(&input->tail, memory_order_relaxed);
    uint32_t head = atomic_load_explicit(&input->head, memory_order_acquire);
    if (tail == head) return 0;
    *frame = input->queue[tail % PC_QUEUE_SIZE];
    atomic_store_explicit(&input->tail, tail + 1, memory_order_release);
    return 1;
}
float pc_input_peak(PCInput *input) { uint32_t bits = atomic_load(&input->peakBits); float v; memcpy(&v, &bits, sizeof(v)); return v; }
uint32_t pc_input_overruns(PCInput *input) { return atomic_load(&input->overruns); }
int32_t pc_input_error(PCInput *input) { return atomic_load(&input->error); }
double pc_input_sample_rate(PCInput *input) { return input->sampleRate; }
double pc_input_last_buffer_time(PCInput *input) { return atomic_load_explicit(&input->lastBufferTime, memory_order_relaxed); }
