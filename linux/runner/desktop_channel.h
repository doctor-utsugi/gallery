#ifndef RUNNER_DESKTOP_CHANNEL_H_
#define RUNNER_DESKTOP_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>

// Registers the "gallery/desktop" method channel: file clipboard, trash,
// "show in file manager" and the folder picker.
void desktop_channel_register(FlView* view);

#endif  // RUNNER_DESKTOP_CHANNEL_H_
