#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ogg/ogg.h>
#include <opus/opusenc.h>
#include <vorbis/vorbisenc.h>

typedef struct {
    FILE *file;
    OggOpusEnc *opus;
    vorbis_info info;
    vorbis_dsp_state dsp;
    vorbis_block block;
    ogg_stream_state stream;
    int info_ready, dsp_ready, block_ready, stream_ready;
    int channels;
} AudioOgg;

void audio_ogg_close(AudioOgg *writer) {
    if (!writer) return;
    if (writer->opus) ope_encoder_destroy(writer->opus);
    // A partially initialized writer may own only some codec objects. Release each structure only
    // after its initialization succeeded.
    if (writer->stream_ready) ogg_stream_clear(&writer->stream);
    if (writer->block_ready) vorbis_block_clear(&writer->block);
    if (writer->dsp_ready) vorbis_dsp_clear(&writer->dsp);
    if (writer->info_ready) vorbis_info_clear(&writer->info);
    if (writer->file) fclose(writer->file);
    free(writer);
}

static int pages(AudioOgg *writer, int flush) {
    ogg_page page;
    // During normal writes the stream can buffer packets. Flushing forces the final page out at
    // completion.
    while (flush ? ogg_stream_flush(&writer->stream, &page) : ogg_stream_pageout(&writer->stream, &page)) {
        if (fwrite(page.header, 1, page.header_len, writer->file) != (size_t)page.header_len ||
            fwrite(page.body, 1, page.body_len, writer->file) != (size_t)page.body_len) return -1;
    }
    return 0;
}

/* A negative mapping selects Vorbis. Other values are Opus channel mapping families. */
AudioOgg *audio_ogg_open_mapped(const char *path, int mapping, int sample_rate, int channels,
                         const char **tags, int tag_count, int bitrate, float quality) {
    AudioOgg *writer = calloc(1, sizeof(*writer));
    if (!writer) return NULL;
    writer->channels = channels;
    if (mapping >= 0) {
        OggOpusComments *comments = ope_comments_create();
        if (!comments) goto fail;
        for (int i = 0; i < tag_count; ++i) ope_comments_add_string(comments, tags[i]);
        int error;
        writer->opus = ope_encoder_create_file(path, comments, sample_rate, channels, mapping, &error);
        ope_comments_destroy(comments);
        if (!writer->opus) goto fail;
        if (bitrate > 0 && ope_encoder_ctl(writer->opus, OPUS_SET_BITRATE(bitrate)) != OPE_OK) goto fail;
        return writer;
    }
    writer->file = fopen(path, "wb");
    if (!writer->file) goto fail;
    vorbis_info_init(&writer->info);
    writer->info_ready = 1;
    int setup = bitrate > 0
        ? vorbis_encode_init(&writer->info, channels, sample_rate, -1, bitrate, -1)
        : vorbis_encode_init_vbr(&writer->info, channels, sample_rate, quality);
    if (setup) goto fail;
    if (vorbis_analysis_init(&writer->dsp, &writer->info)) goto fail;
    writer->dsp_ready = 1;
    if (vorbis_block_init(&writer->dsp, &writer->block)) goto fail;
    writer->block_ready = 1;
    if (ogg_stream_init(&writer->stream, (int)arc4random())) goto fail;
    writer->stream_ready = 1;

    vorbis_comment comments;
    vorbis_comment_init(&comments);
    for (int i = 0; i < tag_count; ++i) vorbis_comment_add(&comments, tags[i]);
    ogg_packet identification, comment, codebook;
    int failed = vorbis_analysis_headerout(&writer->dsp, &comments, &identification, &comment, &codebook) ||
                 ogg_stream_packetin(&writer->stream, &identification) ||
                 ogg_stream_packetin(&writer->stream, &comment) ||
                 ogg_stream_packetin(&writer->stream, &codebook) || pages(writer, 1);
    vorbis_comment_clear(&comments);
    if (!failed) return writer;
fail:
    audio_ogg_close(writer);
    return NULL;
}

int audio_ogg_write(AudioOgg *writer, const float *pcm, int frames) {
    if (writer->opus) return ope_encoder_write_float(writer->opus, pcm, frames);
    if (frames > 0) {
        float **buffer = vorbis_analysis_buffer(&writer->dsp, frames);
        if (!buffer) return -1;
        for (int c = 0; c < writer->channels; ++c)
            for (int i = 0; i < frames; ++i) buffer[c][i] = pcm[i * writer->channels + c];
    }
    if (vorbis_analysis_wrote(&writer->dsp, frames)) return -1;
    while (vorbis_analysis_blockout(&writer->dsp, &writer->block) == 1) {
        if (vorbis_analysis(&writer->block, NULL) || vorbis_bitrate_addblock(&writer->block)) return -1;
        ogg_packet packet;
        while (vorbis_bitrate_flushpacket(&writer->dsp, &packet)) {
            if (ogg_stream_packetin(&writer->stream, &packet) || pages(writer, 0)) return -1;
        }
    }
    return 0;
}

int audio_ogg_finish(AudioOgg *writer) {
    if (writer->opus) return ope_encoder_drain(writer->opus);
    if (audio_ogg_write(writer, NULL, 0) || pages(writer, 1)) return -1;
    return fflush(writer->file);
}

#include <opus/opusfile.h>
#include <vorbis/vorbisfile.h>

typedef struct {
    OggOpusFile *opus;
    OggVorbis_File vorbis;
    int is_vorbis;
    int channels;
    long rate;
} AudioOggReader;

void audio_ogg_reader_close(AudioOggReader *reader) {
    if (!reader) return;
    if (reader->opus) op_free(reader->opus);
    if (reader->is_vorbis) ov_clear(&reader->vorbis);
    free(reader);
}

AudioOggReader *audio_ogg_read_open_mapped(const char *path, int *mapping, int *rate, int *channels, int64_t *frames) {
    AudioOggReader *reader = calloc(1, sizeof(*reader));
    if (!reader) return NULL;
    int error = 0;
    reader->opus = op_open_file(path, &error);
    if (reader->opus) {
        const OpusHead *first = op_head(reader->opus, 0);
        if (!first) goto fail;
        *mapping = first->mapping_family;
        reader->channels = first->channel_count;
        reader->rate = 48000;
        for (int i = 1; i < op_link_count(reader->opus); ++i) {
            const OpusHead *link = op_head(reader->opus, i);
            if (!link || link->channel_count != reader->channels ||
                (link->mapping_family == 255) != (*mapping == 255)) goto fail;
        }
        *frames = op_pcm_total(reader->opus, -1);
    } else if (!ov_fopen(path, &reader->vorbis)) {
        reader->is_vorbis = 1;
        *mapping = -1;
        vorbis_info *info = ov_info(&reader->vorbis, 0);
        if (!info) goto fail;
        reader->channels = info->channels;
        reader->rate = info->rate;
        for (int i = 1; i < ov_streams(&reader->vorbis); ++i) {
            info = ov_info(&reader->vorbis, i);
            if (!info || info->channels != reader->channels || info->rate != reader->rate) goto fail;
        }
        *frames = ov_pcm_total(&reader->vorbis, -1);
    } else goto fail;
    if (reader->channels < 1 || reader->channels > 8 || reader->rate <= 0) goto fail;
    *rate = (int)reader->rate;
    *channels = reader->channels;
    return reader;
fail:
    audio_ogg_reader_close(reader);
    return NULL;
}

int audio_ogg_read(AudioOggReader *reader, float *interleaved, int frames) {
    if (reader->opus) return op_read_float(reader->opus, interleaved, frames * reader->channels, NULL);
    float **pcm;
    int stream;
    long count = ov_read_float(&reader->vorbis, &pcm, frames, &stream);
    if (count <= 0) return (int)count;
    for (int i = 0; i < count; ++i)
        for (int c = 0; c < reader->channels; ++c) interleaved[i * reader->channels + c] = pcm[c][i];
    return (int)count;
}

int audio_ogg_tag_count(AudioOggReader *reader) {
    if (reader->opus) return op_tags(reader->opus, 0)->comments;
    return ov_comment(&reader->vorbis, 0)->comments;
}

const char *audio_ogg_tag(AudioOggReader *reader, int index, int *length) {
    if (index < 0 || index >= audio_ogg_tag_count(reader)) return NULL;
    if (reader->opus) {
        const OpusTags *tags = op_tags(reader->opus, 0);
        *length = tags->comment_lengths[index];
        return tags->user_comments[index];
    }
    const vorbis_comment *tags = ov_comment(&reader->vorbis, 0);
    *length = tags->comment_lengths[index];
    return tags->user_comments[index];
}

int audio_ogg_source_bitrate(AudioOggReader *reader) {
    if (reader->opus) return op_bitrate(reader->opus, -1);
    const vorbis_info *info = ov_info(&reader->vorbis, 0);
    return info && info->bitrate_nominal > 0 ? (int)info->bitrate_nominal : 0;
}
