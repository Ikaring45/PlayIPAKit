// Original local playback test. Frames.mp4 is a silent FFmpeg test pattern.
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

@interface FramesDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) AVPlayer *player;
@end

@implementation FramesDelegate
- (void)toggle:(UIButton *)button {
    if (self.player.rate > 0) {
        [self.player pause];
        [button setTitle:@"Resume" forState:UIControlStateNormal];
    } else {
        [self.player play];
        [button setTitle:@"Pause" forState:UIControlStateNormal];
    }
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    UIView *view = controller.view;
    view.backgroundColor = [UIColor whiteColor];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(35,134,320,50)];
    title.font = [UIFont boldSystemFontOfSize:32];
    title.text = @"Local playback";
    [view addSubview:title];
    UILabel *detail = [[UILabel alloc] initWithFrame:CGRectMake(35,190,320,30)];
    detail.text = @"6 seconds   /   24 fps   /   Silent";
    detail.textColor = [UIColor grayColor];
    [view addSubview:detail];

    NSURL *url = [[NSBundle mainBundle] URLForResource:@"Frames" withExtension:@"mp4"];
    if (!url) return NO;
    self.player = [AVPlayer playerWithURL:url];
    self.player.muted = YES;
    AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:self.player];
    layer.frame = CGRectMake(35,260,320,180);
    [view.layer addSublayer:layer];

    UIButton *button = [[UIButton alloc] initWithFrame:CGRectMake(35,476,320,54)];
    button.backgroundColor = [UIColor systemBlueColor];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitle:@"Pause" forState:UIControlStateNormal];
    [button addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:button];
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    [self.player play];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(FramesDelegate.class));
    }
}
