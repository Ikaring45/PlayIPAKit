#import <UIKit/UIKit.h>
#import <CoreData/CoreData.h>

static NSManagedObjectContext *makeContext(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc]
        initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    return context;
}

static NSArray *fetchRecords(NSManagedObjectContext *context) {
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Record"];
    if (!request) return nil;
    NSError *error = nil;
    NSArray *rows = [context executeFetchRequest:request error:&error];
    return error ? nil : rows;
}

static BOOL matchesRecord(NSManagedObject *row, NSString *title, long long amount) {
    NSString *storedTitle = [row valueForKey:@"title"];
    NSNumber *storedAmount = [row valueForKey:@"amount"];
    return [storedTitle isEqualToString:title] && storedAmount.longLongValue == amount;
}

static BOOL exerciseRecords(void) {
    NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Records" withExtension:@"momd"];
    if (!modelURL) return NO;
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    if (!model) return NO;
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc]
        initWithManagedObjectModel:model];
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    NSURL *storeURL = [documents URLByAppendingPathComponent:@"Records.sqlite"];
    if (!storeURL) return NO;
    NSError *error = nil;
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType
        configuration:nil URL:storeURL options:nil error:&error];
    if (!store || error) return NO;

    // Both values exceed 32 bits. Each read uses a fresh context.
    NSManagedObjectContext *writer = makeContext(coordinator);
    if (!writer) return NO;
    NSManagedObject *inserted = [NSEntityDescription insertNewObjectForEntityForName:@"Record"
                                                           inManagedObjectContext:writer];
    if (!inserted) return NO;
    [inserted setValue:@"First" forKey:@"title"];
    [inserted setValue:[NSNumber numberWithLongLong:4294967303LL] forKey:@"amount"];
    if (![writer save:&error] || error) return NO;

    NSManagedObjectContext *editor = makeContext(coordinator);
    if (!editor || editor == writer) return NO;
    NSArray *rows = fetchRecords(editor);
    if (rows.count != 1) return NO;
    NSManagedObject *edited = rows.firstObject;
    if (edited == inserted || !matchesRecord(edited, @"First", 4294967303LL)) return NO;
    [edited setValue:@"Updated" forKey:@"title"];
    [edited setValue:[NSNumber numberWithLongLong:8589934601LL] forKey:@"amount"];
    if (![editor save:&error] || error) return NO;

    NSManagedObjectContext *remover = makeContext(coordinator);
    if (!remover || remover == editor) return NO;
    rows = fetchRecords(remover);
    if (rows.count != 1) return NO;
    NSManagedObject *saved = rows.firstObject;
    if (saved == edited || !matchesRecord(saved, @"Updated", 8589934601LL)) return NO;
    [remover deleteObject:saved];
    if (![remover save:&error] || error) return NO;

    NSManagedObjectContext *reader = makeContext(coordinator);
    if (!reader || reader == remover) return NO;
    rows = fetchRecords(reader);
    return rows != nil && rows.count == 0;
}

static BOOL recordsPassed;

@interface RecordsDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation RecordsDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    controller.view.backgroundColor = UIColor.whiteColor;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(32, 180, 280, 56)];
    label.textColor = UIColor.blackColor;
    label.text = recordsPassed ? @"Records OK" : @"Failed";
    [controller.view addSubview:label];
    window.rootViewController = controller;
    self.window = window;
    [window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        recordsPassed = exerciseRecords();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(RecordsDelegate.class));
    }
}
