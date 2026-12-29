#import "Careful.h"

// What the app takes from RNNoise (fetched by scripts/fetch-rnnoise.sh and built with the app).
typedef struct DenoiseState DenoiseState;
DenoiseState *rnnoise_create(void *model);
void rnnoise_destroy(DenoiseState *st);
float rnnoise_process_frame(DenoiseState *st, float *out, const float *in);
