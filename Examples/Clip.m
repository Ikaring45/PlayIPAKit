// Original PlayIPAKit sample. The same button is wider than its parent in both states.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

static void caption(UIView *view, CGRect frame, NSString *text, UIFont *font,
                    UIColor *color, NSTextAlignment alignment) {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.textAlignment = alignment;
    [view addSubview:label];
}

static void mark(UIView *view, CGRect frame, UIColor *color) {
    UILabel *rule = [[UILabel alloc] initWithFrame:frame];
    rule.backgroundColor = color;
    [view addSubview:rule];
}

@interface ClipDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation ClipDelegate
- (void)toggle:(UIButton *)button {
    UIView *parent = button.superview;
    parent.clipsToBounds = !parent.clipsToBounds;
    NSString *title = parent.layer.masksToBounds ? @"Show full width" : @"Clip to parent";
    [button setTitle:title forState:UIControlStateNormal];
}

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    UIView *view = controller.view;
    view.backgroundColor = UIColor.whiteColor;
    UIColor *blue = [UIColor colorWithRed:0.0625 green:0.3125 blue:0.75 alpha:1];
    UIColor *ink = [UIColor colorWithRed:0.0625 green:0.125 blue:0.25 alpha:1];
    UIColor *slate = [UIColor colorWithRed:0.3125 green:0.375 blue:0.5 alpha:1];
    UIFont *small = [UIFont boldSystemFontOfSize:13];
    UIFont *body = [UIFont systemFontOfSize:17];
    mark(view, CGRectMake(32, 74, 32, 4), blue);
    caption(view, CGRectMake(32, 90, 326, 24), @"PLAYIPAKIT   /   ORIGINAL SAMPLE",
            small, blue, NSTextAlignmentLeft);
    caption(view, CGRectMake(32, 132, 326, 56), @"View clipping",
            [UIFont boldSystemFontOfSize:38], ink, NSTextAlignmentLeft);
    caption(view, CGRectMake(32, 194, 326, 28), @"The button is wider than its parent.",
            body, slate, NSTextAlignmentLeft);

    // The two pairs of ticks mark the parent and the full button extent.
    caption(view, CGRectMake(96, 322, 198, 26), @"PARENT   /   198 PT", small, slate, NSTextAlignmentCenter);
    mark(view, CGRectMake(96, 352, 198, 1), slate);
    mark(view, CGRectMake(96, 352, 1, 24), slate);
    mark(view, CGRectMake(293, 352, 1, 24), slate);
    UIView *parent = [[UIView alloc] initWithFrame:CGRectMake(96, 386, 198, 72)];
    parent.layer.masksToBounds = YES;
    UIButton *button = [[UIButton alloc] initWithFrame:CGRectMake(-64, 0, 326, 72)];
    button.backgroundColor = blue;
    [button setTitle:@"Show full width" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [button addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];
    [parent addSubview:button];
    [view addSubview:parent];
    mark(view, CGRectMake(32, 468, 1, 24), blue);
    mark(view, CGRectMake(357, 468, 1, 24), blue);
    mark(view, CGRectMake(32, 491, 326, 1), blue);
    caption(view, CGRectMake(32, 498, 326, 26), @"BUTTON   /   326 PT", small, blue, NSTextAlignmentCenter);

    mark(view, CGRectMake(32, 658, 326, 1), slate);
    caption(view, CGRectMake(32, 682, 326, 32), @"Tap the center to compare",
            [UIFont boldSystemFontOfSize:21], ink, NSTextAlignmentLeft);
    caption(view, CGRectMake(32, 720, 326, 28), @"The button keeps its original size.",
            body, slate, NSTextAlignmentLeft);
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(ClipDelegate.class));
    }
}
