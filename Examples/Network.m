#import <UIKit/UIKit.h>

// Both rows are populated by the guest's own URLSession callbacks. Only the
// expected page with a successful status can show the verified body length.
static NSString *describeResponse(NSString *scheme, NSData *data, NSURLResponse *response, NSError *error) {
    if (error) {
        if (error.code == NSURLErrorNotConnectedToInternet)
            return [scheme stringByAppendingString:@" offline"];
        if (error.code == NSURLErrorAppTransportSecurityRequiresSecureConnection)
            return [scheme stringByAppendingString:@" blocked by ATS"];
        return [NSString stringWithFormat:@"%@ error %ld", scheme, (long)error.code];
    }
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    if (status >= 300 && status < 400)
        return [NSString stringWithFormat:@"%@ %ld redirect", scheme, (long)status];
    if (status != 200)
        return [NSString stringWithFormat:@"%@ status %ld", scheme, (long)status];
    if (data.length > 0 && data.length <= 65536) {
        NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if ([body containsString:@"<title>Example Domain</title>"])
            return [NSString stringWithFormat:@"%@ 200 · Example Domain · %lu B", scheme, (unsigned long)data.length];
    }
    return [scheme stringByAppendingString:@" unexpected content"];
}

static void loadPage(UIView *view, CGFloat y, NSString *scheme, NSString *address) {
    UILabel *row = [[UILabel alloc] initWithFrame:CGRectMake(28, y, 334, 44)];
    row.font = [UIFont systemFontOfSize:16];
    row.textColor = UIColor.blackColor;
    row.text = [scheme stringByAppendingString:@" pending"];
    [view addSubview:row];
    NSURL *url = [NSURL URLWithString:address];
    [[NSURLSession.sharedSession dataTaskWithURL:url
                              completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *result = describeResponse(scheme, data, response, error);
        dispatch_async(dispatch_get_main_queue(), ^{
            row.text = result;
        });
    }] resume];
}

@interface NetworkDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation NetworkDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    UIView *view = controller.view;
    view.backgroundColor = UIColor.whiteColor;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(28, 120, 334, 30)];
    title.font = [UIFont boldSystemFontOfSize:15];
    title.textColor = UIColor.systemBlueColor;
    title.text = @"URLSession";
    [view addSubview:title];
    UILabel *domain = [[UILabel alloc] initWithFrame:CGRectMake(28, 150, 334, 50)];
    domain.font = [UIFont boldSystemFontOfSize:32];
    domain.textColor = UIColor.blackColor;
    domain.text = @"example.com";
    [view addSubview:domain];
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    loadPage(view, 222, @"HTTPS", @"https://example.com/");
    loadPage(view, 270, @"HTTP", @"http://example.com/");
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(NetworkDelegate.class));
    }
}
