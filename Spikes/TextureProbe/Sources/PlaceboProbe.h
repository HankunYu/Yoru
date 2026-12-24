#ifndef PlaceboProbe_h
#define PlaceboProbe_h

#include <stdbool.h>

/// M0c of Docs/VisionOS.md: libplacebo on MoltenVK, as mpv's gpu-next uses it, drawing
/// straight into a Metal texture that RealityKit handed out.
typedef struct PlaceboProbe PlaceboProbe;

PlaceboProbe *placebo_probe_create(void);
void placebo_probe_destroy(PlaceboProbe *probe);

/// Imports `metalTexture` (an `id<MTLTexture>`) as a render target of the named
/// libplacebo format, renders into it, and waits for the GPU. False if any step failed.
bool placebo_probe_render(PlaceboProbe *probe, void *metalTexture, int width, int height,
                          const char *formatName, double time);

/// What the device can import, then the last error if there was one.
const char *placebo_probe_status(PlaceboProbe *probe);

#endif
