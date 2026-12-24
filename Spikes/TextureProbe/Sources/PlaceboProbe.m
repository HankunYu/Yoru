#import <Foundation/Foundation.h>
#include <libplacebo/log.h>
#include <libplacebo/renderer.h>
#include <libplacebo/vulkan.h>
#include "PlaceboProbe.h"

struct PlaceboProbe {
    pl_log log;
    pl_vk_inst instance;
    pl_vulkan vulkan;
    pl_renderer renderer;
    pl_tex source;
    char capabilities[256];
    char lastError[512];
    char status[800];
};

static void logMessage(void *priv, enum pl_log_level level, const char *message) {
    PlaceboProbe *probe = priv;
    if (level <= PL_LOG_ERR) {
        snprintf(probe->lastError, sizeof(probe->lastError), "%s", message);
    }
    if (level <= PL_LOG_WARN) {
        NSLog(@"[placebo %d] %s", level, message);
    }
}

PlaceboProbe *placebo_probe_create(void) {
    PlaceboProbe *probe = calloc(1, sizeof(PlaceboProbe));
    probe->log = pl_log_create(PL_API_VER, pl_log_params(
        .log_cb = logMessage, .log_priv = probe, .log_level = PL_LOG_INFO,
    ));
    probe->instance = pl_vk_inst_create(probe->log, pl_vk_inst_params(
        .get_proc_addr = vkGetInstanceProcAddr,
    ));
    if (probe->instance) {
        probe->vulkan = pl_vulkan_create(probe->log, pl_vulkan_params(
            .instance = probe->instance->instance,
            .get_proc_addr = probe->instance->get_proc_addr,
            .allow_software = true,
        ));
    }
    if (!probe->vulkan) {
        snprintf(probe->capabilities, sizeof(probe->capabilities), "no Vulkan device");
        return probe;
    }
    pl_gpu gpu = probe->vulkan->gpu;
    snprintf(probe->capabilities, sizeof(probe->capabilities), "import: Metal texture %s, IOSurface %s",
             (gpu->import_caps.tex & PL_HANDLE_MTL_TEX) ? "yes" : "no",
             (gpu->import_caps.tex & PL_HANDLE_IOSURFACE) ? "yes" : "no");
    probe->renderer = pl_renderer_create(probe->log, gpu);

    // A small checkerboard to draw from: rendering it is a real render pass into the
    // target, with sampling and scaling, as a video frame would be.
    enum { size = 64 };
    static uint8_t pixels[size * size * 4];
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            bool isLight = ((x / 8) + (y / 8)) % 2 == 0;
            uint8_t *pixel = &pixels[(y * size + x) * 4];
            pixel[0] = isLight ? 235 : 40;
            pixel[1] = isLight ? 200 : 90;
            pixel[2] = isLight ? 60 : 200;
            pixel[3] = 255;
        }
    }
    probe->source = pl_tex_create(gpu, pl_tex_params(
        .w = size, .h = size, .format = pl_find_named_fmt(gpu, "rgba8"),
        .sampleable = true, .host_writable = true,
    ));
    if (probe->source) {
        pl_tex_upload(gpu, pl_tex_transfer_params(.tex = probe->source, .ptr = pixels));
    }
    return probe;
}

void placebo_probe_destroy(PlaceboProbe *probe) {
    if (!probe) return;
    if (probe->vulkan) {
        pl_gpu_finish(probe->vulkan->gpu);
        pl_tex_destroy(probe->vulkan->gpu, &probe->source);
    }
    pl_renderer_destroy(&probe->renderer);
    pl_vulkan_destroy(&probe->vulkan);
    pl_vk_inst_destroy(&probe->instance);
    pl_log_destroy(&probe->log);
    free(probe);
}

bool placebo_probe_render(PlaceboProbe *probe, void *metalTexture, int width, int height,
                          const char *formatName, double time) {
    if (!probe->vulkan || !probe->source) return false;
    pl_gpu gpu = probe->vulkan->gpu;
    pl_fmt format = pl_find_named_fmt(gpu, formatName);
    if (!format) {
        snprintf(probe->lastError, sizeof(probe->lastError), "no libplacebo format named %s", formatName);
        return false;
    }
    bool canBlit = format->caps & PL_FMT_CAP_BLITTABLE;
    // Imported anew for every drawable; nothing is assumed about the queue reusing them.
    pl_tex target = pl_tex_create(gpu, pl_tex_params(
        .w = width, .h = height, .format = format,
        .renderable = true, .blit_dst = canBlit,
        .import_handle = PL_HANDLE_MTL_TEX,
        .shared_mem = { .handle = { .handle = metalTexture } },
    ));
    if (!target) return false;

    if (canBlit) {
        pl_tex_clear(gpu, target, (float[4]){ 0.02f, 0.02f, 0.02f, 1.0f });
    }
    // The checkerboard in a square that drifts across, so each frame is seen to differ.
    float side = height * 0.6f;
    float x = (float)fmod(time * 0.1, 1.0) * (width - side);
    float y = (height - side) / 2;
    struct pl_frame image = {
        .num_planes = 1,
        .planes = {{ .texture = probe->source, .components = 4, .component_mapping = { 0, 1, 2, 3 } }},
        .repr = pl_color_repr_rgb,
        .color = pl_color_space_srgb,
        .crop = { 0, 0, 64, 64 },
    };
    struct pl_frame output = {
        .num_planes = 1,
        .planes = {{ .texture = target, .components = 4, .component_mapping = { 0, 1, 2, 3 } }},
        .repr = pl_color_repr_rgb,
        .color = pl_color_space_srgb,
        .crop = { x, y, x + side, y + side },
    };
    bool didRender = pl_render_image(probe->renderer, &image, &output, &pl_render_fast_params);
    // The baseline for correctness: nothing is handed on before the GPU has finished.
    pl_gpu_finish(gpu);
    pl_tex_destroy(gpu, &target);
    return didRender;
}

const char *placebo_probe_status(PlaceboProbe *probe) {
    snprintf(probe->status, sizeof(probe->status), "%s%s%s", probe->capabilities,
             probe->lastError[0] ? "; " : "", probe->lastError);
    return probe->status;
}
