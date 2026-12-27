#import <UIKit/UIKit.h>
extern NSString *ticketLabel(int);
extern int ticketPrice(int);

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@interface IndexController : UIViewController
@end
@interface DetailController : UIViewController
@end

@implementation IndexController
- (void)viewDidLoad {
    [super viewDidLoad];
    UIButton *button = [[UIButton alloc] initWithFrame:self.view.bounds];
    button.backgroundColor = UIColor.systemIndigoColor;
    [button setTitle:ticketLabel(3) forState:UIControlStateNormal];
    [button addTarget:self action:@selector(open:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
}
- (void)open:(UIButton *)sender {
    if (ticketPrice(3) == 210) {
#ifdef MODAL
        [self presentViewController:[DetailController new] animated:YES completion:nil];
#else
        [self.navigationController pushViewController:[DetailController new] animated:YES];
#endif
    }
}
@end
@implementation DetailController
- (void)viewDidLoad {
    [super viewDidLoad];
    UIButton *button = [[UIButton alloc] initWithFrame:self.view.bounds];
    button.backgroundColor = UIColor.systemTealColor;
    [button setTitle:@"Close ticket" forState:UIControlStateNormal];
    [button addTarget:self action:@selector(close:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
}
- (void)close:(UIButton *)sender {
#ifdef MODAL
    [self dismissViewControllerAnimated:YES completion:nil];
#else
    [self.navigationController popViewControllerAnimated:YES];
#endif
}
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[IndexController new]];
    self.window = window;
    [window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
