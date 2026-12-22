// Linked only into Developer ID distributions, never into the store runner.
#import <Sparkle/Sparkle.h>

void navoCheckForUpdates(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static SPUStandardUpdaterController *controller;
        if (!controller) {
            controller = [[SPUStandardUpdaterController alloc]
                initWithStartingUpdater:YES updaterDelegate:nil userDriverDelegate:nil];
        }
        if (controller.updater.canCheckForUpdates) [controller checkForUpdates:nil];
    });
}
