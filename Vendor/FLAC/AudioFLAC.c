#include <FLAC/stream_decoder.h>
#include <FLAC/stream_encoder.h>
#include <stddef.h>

typedef int (*PCMCallback)(void *, const FLAC__int32 *const *, unsigned, unsigned, unsigned);
typedef struct {
    PCMCallback receive;
    void *context;
    int error;
} Decode;

static FLAC__StreamDecoderWriteStatus decoded(const FLAC__StreamDecoder *decoder, const FLAC__Frame *frame,
        const FLAC__int32 *const channels[], void *context) {
    (void)decoder;
    Decode *state = context;
    // Forward the decoder’s planar signed integer samples to the caller with the block’s true
    // precision. A refusal aborts decoding.
    if (state->receive(state->context, channels, frame->header.blocksize, frame->header.channels, frame->header.bits_per_sample)) {
        state->error = 1;
        return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
    }
    return FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE;
}

static void failed(const FLAC__StreamDecoder *decoder, FLAC__StreamDecoderErrorStatus status, void *context) {
    (void)decoder;
    (void)status;
    ((Decode *)context)->error = 1;
}

int audio_flac_read(const char *path, PCMCallback receive, void *context) {
    FLAC__StreamDecoder *decoder = FLAC__stream_decoder_new();
    if (!decoder) return -1;
    Decode state = {receive, context, 0};
    FLAC__stream_decoder_set_md5_checking(decoder, true);
    FLAC__StreamDecoderInitStatus status = FLAC__stream_decoder_init_file(decoder, path, decoded, NULL, failed, &state);
    int ok = status == FLAC__STREAM_DECODER_INIT_STATUS_OK && FLAC__stream_decoder_process_until_end_of_stream(decoder);
    int verified = FLAC__stream_decoder_finish(decoder);
    FLAC__stream_decoder_delete(decoder);
    // Require successful decoding and the decoder’s final verification before accepting its output.
    return ok && verified && !state.error ? 0 : -1;
}

FLAC__StreamEncoder *audio_flac_open_configured(const char *path, unsigned rate, unsigned channels, unsigned bits, uint64_t frames, unsigned compression) {
    FLAC__StreamEncoder *encoder = FLAC__stream_encoder_new();
    if (!encoder) return NULL;
    if (!FLAC__stream_encoder_set_channels(encoder, channels) ||
        !FLAC__stream_encoder_set_bits_per_sample(encoder, bits) ||
        !FLAC__stream_encoder_set_sample_rate(encoder, rate) ||
        !FLAC__stream_encoder_set_total_samples_estimate(encoder, frames) ||
        !FLAC__stream_encoder_set_compression_level(encoder, compression) ||
        FLAC__stream_encoder_init_file(encoder, path, NULL, NULL) != FLAC__STREAM_ENCODER_INIT_STATUS_OK) {
        FLAC__stream_encoder_delete(encoder);
        return NULL;
    }
    return encoder;
}

int audio_flac_write(FLAC__StreamEncoder *encoder, const FLAC__int32 *interleaved, unsigned frames) {
    return FLAC__stream_encoder_process_interleaved(encoder, interleaved, frames) ? 0 : -1;
}

int audio_flac_finish(FLAC__StreamEncoder *encoder) { return FLAC__stream_encoder_finish(encoder) ? 0 : -1; }
void audio_flac_close(FLAC__StreamEncoder *encoder) { FLAC__stream_encoder_delete(encoder); }
