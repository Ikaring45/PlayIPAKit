#import <UIKit/UIKit.h>

@interface DemoDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation DemoDelegate
- (void)pressed:(UIButton *)button {
    [button setTitle:@"Tapped!" forState:UIControlStateNormal];
    button.backgroundColor = UIColor.systemGreenColor;
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    UIButton *button = [[UIButton alloc] initWithFrame:window.bounds];
    button.backgroundColor = UIColor.systemIndigoColor;
    [button setTitle:@"Tap me" forState:UIControlStateNormal];
    [button addTarget:self action:@selector(pressed:) forControlEvents:UIControlEventTouchUpInside];
    [controller.view addSubview:button];
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(DemoDelegate.class));
    }
}
