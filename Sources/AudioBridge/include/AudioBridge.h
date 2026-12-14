#ifndef PROCUE_AUDIO_BRIDGE_H
#define PROCUE_AUDIO_BRIDGE_H
#include <stdint.h>
#include <stddef.h>

typedef struct PCInput PCInput;
typedef struct {
    int hours, minutes, seconds, frames, dropFrame, reverse;
    double hostSeconds;
    double measuredFPS;
    int64_t sampleStart, sampleEnd;
    double sampleRate;
} PCFrame;

PCInput *pc_input_create(void);
int32_t pc_input_start(PCInput *input, uint32_t device, uint32_t channel, double fps);
void pc_input_stop(PCInput *input);
void pc_input_destroy(PCInput *input);
int pc_input_read(PCInput *input, PCFrame *frame);
float pc_input_peak(PCInput *input);
uint32_t pc_input_overruns(PCInput *input);
int32_t pc_input_error(PCInput *input);
double pc_input_sample_rate(PCInput *input);
double pc_input_last_buffer_time(PCInput *input);
double pc_host_seconds(void);

// Offline diagnostic/test path uses the same decoder and frame queue as HAL input.
int pc_input_prepare_decoder(PCInput *input, double sampleRate, double fps);
void pc_input_feed(PCInput *input, float *samples, size_t count);
#endif
