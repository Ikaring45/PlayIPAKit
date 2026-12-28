#import <UIKit/UIKit.h>
#include <pthread.h>

typedef struct {
    int input;
    int result;
} Job;

static void *calculate(void *argument) {
    Job *job = argument;
    if (pthread_main_np()) return NULL;
    job->result = job->input * job->input + 3;
    return &job->result;
}

static BOOL workersPassed;

@interface ThreadsDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation ThreadsDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    controller.view.backgroundColor = UIColor.whiteColor;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(32, 180, 280, 56)];
    label.textColor = UIColor.blackColor;
    label.text = workersPassed ? @"Threads OK" : @"Failed";
    [controller.view addSubview:label];
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        // Each child writes to a separate slot on the still-live main stack.
        Job first = {6, 0}, second = {9, 0};
        pthread_t a, b;
        pthread_attr_t attributes;
        if (pthread_attr_init(&attributes) == 0) {
            if (pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_JOINABLE) == 0 &&
                pthread_attr_setstacksize(&attributes, 256 * 1024) == 0 &&
                pthread_attr_setguardsize(&attributes, 16384) == 0) {
                int startedA = pthread_create(&a, &attributes, calculate, &first);
                int startedB = pthread_create(&b, &attributes, calculate, &second);
                void *answerA = NULL, *answerB = NULL;
                // Always join every started child, even if the other one failed.
                BOOL joinedA = startedA == 0 && pthread_join(a, &answerA) == 0;
                BOOL joinedB = startedB == 0 && pthread_join(b, &answerB) == 0;
                workersPassed = joinedA && joinedB &&
                    answerA == &first.result && answerB == &second.result &&
                    first.result == 39 && second.result == 84;
            }
            if (pthread_attr_destroy(&attributes) != 0) workersPassed = NO;
        }
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(ThreadsDelegate.class));
    }
}
