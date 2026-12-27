#import <UIKit/UIKit.h>

@interface PaintDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation PaintDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIImage *source = [UIImage imageNamed:@"Color"];
    if (!source) return NO;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(160, 100) format:format];
    UIImage *result = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [source drawInRect:CGRectMake(16, 18, 128, 64) blendMode:kCGBlendModeNormal alpha:1];
    }];
    if (!result) return NO;

    UIViewController *controller = [UIViewController new];
    controller.view.backgroundColor = [UIColor whiteColor];
    UIImageView *picture = [[UIImageView alloc] initWithFrame:CGRectMake(35, 260, 320, 200)];
    picture.image = result;
    [controller.view addSubview:picture];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(PaintDelegate.class));
    }
}
