#import <UIKit/UIKit.h>

// Never display the server's full JSON, which can include request metadata.
// Check the exact value of the echoed data field in both common formats.
static NSString *describeResponse(NSData *data, NSURLResponse *response, NSError *error) {
    if (error) {
        if (error.code == NSURLErrorNotConnectedToInternet) return @"POST offline";
        if (error.code == NSURLErrorResourceUnavailable) return @"POST not permitted";
        return [NSString stringWithFormat:@"POST error %ld", (long)error.code];
    }
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    if (status != 200) return [NSString stringWithFormat:@"POST status %ld", (long)status];
    if (data.length > 0 && data.length <= 65536) {
        NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if ([body containsString:@"\"data\": \"PlayIPAKit echo\""] ||
            [body containsString:@"\"data\":\"PlayIPAKit echo\""]) {
            return [NSString stringWithFormat:@"POST 200 · Echo verified · %lu B", (unsigned long)data.length];
        }
    }
    return @"POST echo mismatch";
}

static void postExample(UIView *view) {
    UILabel *row = [[UILabel alloc] initWithFrame:CGRectMake(28, 222, 334, 44)];
    row.font = [UIFont systemFontOfSize:16];
    row.textColor = UIColor.blackColor;
    row.text = @"POST pending";
    [view addSubview:row];
    NSURL *url = [NSURL URLWithString:@"https://httpbin.org/post"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"text/plain" forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = [@"PlayIPAKit echo" dataUsingEncoding:NSUTF8StringEncoding];
    [[NSURLSession.sharedSession dataTaskWithRequest:request
                                  completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *result = describeResponse(data, response, error);
        dispatch_async(dispatch_get_main_queue(), ^{
            row.text = result;
        });
    }] resume];
}

@interface PostDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation PostDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    UIView *view = controller.view;
    view.backgroundColor = UIColor.whiteColor;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(28, 120, 334, 30)];
    title.font = [UIFont boldSystemFontOfSize:15];
    title.textColor = UIColor.systemBlueColor;
    title.text = @"URLSession  /  POST";
    [view addSubview:title];
    UILabel *domain = [[UILabel alloc] initWithFrame:CGRectMake(28, 150, 334, 50)];
    domain.font = [UIFont boldSystemFontOfSize:32];
    domain.textColor = UIColor.blackColor;
    domain.text = @"httpbin.org/post";
    [view addSubview:domain];
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    postExample(view);
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(PostDelegate.class));
    }
}
