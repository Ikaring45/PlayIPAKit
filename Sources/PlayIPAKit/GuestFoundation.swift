import Foundation

extension UIKitGuest {
    // Values and object references stay in the guest. Numeric keys use value equality.
    struct Collections {
        var rgba = [Int:[Double]]()
        var expressions = [Int:NSRegularExpression]()
        var matches = [Int:[NSRange]]()
        var indexSets = [Int:IndexSet]()
        var characterSets = [Int:CharacterSet]()
        var timeZones = [Int:TimeZone]()
        var zoneNames = [String:Int]()
        var dates = [Int:Double]()
        var numberTypes = [Int:UInt8]()
        var typeNames = [UInt8:Int]()
        var floating = [Int:Double]()
        var numbers = [Int:Int]()
        var arrays = [Int:[Int]]()
        var multiplicity = [Int:[String:Int]]()
        var arrayMessageEntry = 0
        var nextArrayMessage = 0
        var weakPointerArrays = [Int:[Int]]()
        var dictionaries = [Int:[String:Int]]()
        var cacheCosts = [Int:[String:Int]]()
        var center = 0
        var pendingNotifications = [String:Int]()
        var deliveredNotifications = [String:Int]()
        var observers = [(target:Int,action:Int,name:String?,sender:Int)]()
        var data = [Int:Data]()
        var files = [String:Data]()
        var directoryModes = [String:Int]()
        var modelFiles = [String:GuestModel]()
        var models = [Int:GuestModel]()
        // Virtual files, including materialized MP4s. SQLite has an independent budget.
        static let fileCapacity = 64 << 20
        static let fileCountLimit = 4096
        var freeFileBytes:Int {
            files.reduce(Self.fileCapacity) { max(0,$0 - $1.value.count) }
        }
        mutating func storeFile(_ bytes:Data,at path:String) -> Bool {
            let old = files[path]?.count
            guard (old != nil || files.count < Self.fileCountLimit),
                  bytes.count <= freeFileBytes + (old ?? 0) else { return false }
            files[path] = bytes
            return true
        }
        var uuids = [Int:UUID]()
        var adManager = 0, zeroAdID = 0
        var device = 0
        var screen = 0, defaultTint = 0
        var traits = 0, darkTraits = 0
        var scopedTraits = [Int:Int]()
        var brightness = 0.5
        var manager = 0
        var filePaths = [Int:String]()
        var urls = [Int:URL]()
        var requests = [Int:GuestRequest]()
        var bundles = [String:Data]()
        var bundleIDs = [String:Int]()
        var tables = [String:[String:String]]()
        var bundleInfo = [Int:[String:Any]]()
        var components = [Int:URLComponents]()
        var queryItems = [Int:URLQueryItem]()
        var extendedAttributes = [String:[String:Data]]()
        var attributeCount = 0, attributeBytes = 0
        var excludedFromBackup = Set<String>()
        var directories:Set<String> = ["/App","/App/Library","/App/Documents","/App/Library/Caches","/App/tmp","/App/Library/Application Support"]
        var urlCache = 0
        var suites = [String:Int]()
        var registration = [String:Int]()
        var domains = [Int:Int]()
        var sharedSession = 0
        var websiteStore = 0
        var predicates = [Int:GuestComparison]()
        var formatOperations = 0
        var numberFormatOperations = 0
        var entries = 0, defaults = 0
    }

    var guestOSVersion:OperatingSystemVersion {
        #if os(iOS)
        return ProcessInfo.processInfo.operatingSystemVersion
        #else
        return OperatingSystemVersion(majorVersion:16,minorVersion:0,patchVersion:0)
        #endif
    }
    // Guest-only symbolic constants. Security framework imports are never
    // resolved to host objects or forwarded to the platform keychain.
    static func keychainConstant(_ symbol:String) -> String? {
        switch symbol {
        case "_kSecClass","_kSecClassGenericPassword","_kSecClassInternetPassword",
             "_kSecAttrService","_kSecAttrAccount","_kSecAttrAccessGroup","_kSecAttrGeneric",
             "_kSecAttrAccessible","_kSecAttrSynchronizable","_kSecAttrSynchronizableAny",
             "_kSecAttrLabel","_kSecAttrDescription","_kSecAttrServer",
             "_kSecReturnAttributes","_kSecReturnData","_kSecReturnRef","_kSecReturnPersistentRef",
             "_kSecMatchLimit","_kSecMatchLimitOne","_kSecMatchLimitAll",
             "_kSecValueData","_kSecValueRef","_kSecUseDataProtectionKeychain":
            return String(symbol.dropFirst())
        default: return nil
        }
    }

    static func errorConstant(_ symbol:String) -> String? {
        switch symbol {
        case "_NSPOSIXErrorDomain","_NSCocoaErrorDomain","_NSURLErrorDomain","_NSOSStatusErrorDomain","_NSMachErrorDomain":
            return String(symbol.dropFirst())
        case "_NSLocalizedDescriptionKey","_NSUnderlyingErrorKey": return String(symbol.dropFirst().dropLast(3))
        case "_NSLocalizedFailureReasonErrorKey","_NSLocalizedRecoverySuggestionErrorKey",
             "_NSLocalizedRecoveryOptionsErrorKey","_NSRecoveryAttempterErrorKey",
             "_NSDebugDescriptionErrorKey","_NSHelpAnchorErrorKey","_NSFilePathErrorKey","_NSURLErrorKey":
            return String(symbol.dropFirst().dropLast(8))
        case "_NSStringEncodingErrorKey": return "NSStringEncodingErrorKey"
        default: return nil
        }
    }
    static func fileSystemConstant(_ symbol:String) -> String? {
        switch symbol {
        case "_NSSQLiteStoreType": return "SQLite"
        case "_NSInMemoryStoreType": return "InMemory"
        case "_NSBinaryStoreType": return "Binary"
        // Keep imported option keys distinct in guest dictionaries. Resolving
        // a key does not attach a store or perform a migration.
        case "_NSMigratePersistentStoresAutomaticallyOption","_NSInferMappingModelAutomaticallyOption",
             "_NSPersistentStoreFileProtectionKey","_NSPersistentStoreTimeoutOption",
             "_NSPersistentStoreRemoteChangeNotificationPostOptionKey","_NSPersistentHistoryTrackingKey",
             "_NSSQLitePragmasOption","_NSSQLiteAnalyzeOption","_NSSQLiteManualVacuumOption",
             "_NSReadOnlyPersistentStoreOption","_NSIgnorePersistentStoreVersioningOption",
             "_NSFilePosixPermissions","_NSFileProtectionKey","_NSFileType","_NSFileSize",
             "_NSFileTypeRegular","_NSFileTypeDirectory","_NSFileTypeSymbolicLink",
             "_NSFileCreationDate","_NSFileModificationDate","_NSFileOwnerAccountID","_NSFileGroupOwnerAccountID",
             "_NSFileProtectionNone","_NSFileProtectionComplete","_NSFileProtectionCompleteUnlessOpen",
             "_NSFileProtectionCompleteUntilFirstUserAuthentication",
             "_NSURLNameKey","_NSURLIsDirectoryKey","_NSURLIsRegularFileKey","_NSURLIsSymbolicLinkKey",
             "_NSURLIsHiddenKey","_NSURLFileSizeKey","_NSURLTotalFileSizeKey","_NSURLFileResourceTypeKey",
             "_NSURLFileResourceTypeRegular","_NSURLFileResourceTypeDirectory",
             "_NSURLVolumeAvailableCapacityKey","_NSURLVolumeTotalCapacityKey",
             "_NSURLContentModificationDateKey","_NSURLCreationDateKey","_NSURLAttributeModificationDateKey",
             "_NSURLAddedToDirectoryDateKey","_NSURLTotalFileAllocatedSizeKey","_NSURLIsExcludedFromBackupKey",
             "_NSURLContentTypeKey","_NSURLTypeIdentifierKey",
             "_NSFileSystemSize", "_NSFileSystemFreeSize", "_NSFileSystemNodes",
             "_NSFileSystemFreeNodes", "_NSFileSystemNumber": return String(symbol.dropFirst())
        default: return nil
        }
    }
    // Keep diagnostic text inside the guest. Do not recursively dump userInfo.
    private func guestErrorDescription(_ error:Int,localized:Bool = false) throws -> String {
        let fields = attributes[error] ?? [:]
        let code = fields["code"] ?? 0
        let domain = try fields["domain"].map { try text($0) } ?? "NSError"
        var summary = "Error Domain=" + domain + " Code=" + String(code)
        if let info = fields["userInfo"], let values = collection.dictionaries[info],
           let item = values["sNSLocalizedDescription"] ?? values["NSLocalizedDescription"] ?? values["NSLocalizedDescriptionKey"],
           type(item) == "NSString" || type(item) == "NSMutableString" {
            let reason = try text(item)
            if localized { return reason }
            summary += " \"" + reason + "\""
        }
        return summary
    }

    private func reportCocoaError(_ destination:Int,code:Int) throws {
        if destination != 0 {
            let error = try make("NSError"), domain = try make("NSString")
            stringValues[domain] = "NSCocoaErrorDomain"
            attributes[error] = ["domain":domain,"code":code]
            try cpu.write(destination,error,8)
        }
        cpu.x[0] = 0
    }

    private func writeGuestData(_ object:Int,to url:Int,options:Int,error:Int) throws {
        // The guest volume replaces a value in one operation. Atomic writing
        // and exclusive creation are separate, mutually exclusive modes.
        guard options == 0 || options == 1 || options == 2 else {
            try reportCocoaError(error,code:3328)
            return
        }
        guard let path = collection.filePaths[url] else {
            try reportCocoaError(error,code:518)
            return
        }
        guard path.utf8.count <= 4096, !path.utf8.contains(0), !path.hasSuffix("/"),
              !path.contains("//"), !path.split(separator:"/").contains(where:{ $0 == "." || $0 == ".." }) else {
            try reportCocoaError(error,code:514)
            return
        }
        guard path.hasPrefix("/App/"), !collection.directories.contains(path), !sql.contains(path) else {
            try reportCocoaError(error,code:513)
            return
        }
        guard collection.directories.contains((path as NSString).deletingLastPathComponent) else {
            try reportCocoaError(error,code:4)
            return
        }
        guard options != 2 || collection.files[path] == nil else {
            try reportCocoaError(error,code:516)
            return
        }
        guard let bytes = collection.data[object] else { throw Stop("未知の NSData") }
        guard collection.storeFile(bytes,at:path) else {
            try reportCocoaError(error,code:640)
            return
        }
        cpu.x[0] = 1
    }

    func guestDirectory(_ directory:Int) -> String? {
        [5:"/App/Library",9:"/App/Documents",13:"/App/Library/Caches",14:"/App/Library/Application Support"][directory]
    }
    // Traverse only directories recorded in the guest. A file with a missing
    // parent (including a named SQLite database) cannot create that parent.
    private func guestDirectoryEntries(_ root:String,recursive:Bool,hideDotFiles:Bool) throws -> [String] {
        let prefix = root + "/"
        let paths = collection.directories.union(collection.files.keys).union(sql.virtualPaths)
        var children = [String:[String]]()
        for path in paths where path.hasPrefix(prefix) {
            guard path.utf8.count <= 4096, !path.utf8.contains(0),
                  let slash = path.lastIndex(of:"/") else { throw Stop("ゲストの列挙パスが不正です") }
            let name = path[path.index(after:slash)...]
            if name.isEmpty || name == "." || name == ".." || (hideDotFiles && name.first == ".") { continue }
            let parent = String(path[..<slash])
            if recursive || parent == root { children[parent,default:[]].append(path) }
        }
        var result = [String]()
        func visit(_ directory:String,_ depth:Int) throws {
            guard depth <= 64 else { throw Stop("ディレクトリの階層上限") }
            for path in (children[directory] ?? []).sorted() {
                guard result.count < 4096 else { throw Stop("ディレクトリの列挙上限") }
                result.append(path)
                if recursive && collection.directories.contains(path) { try visit(path,depth+1) }
            }
        }
        try visit(root,0)
        return result
    }
    func numberValue(_ id:Int) throws -> Int? {
        if let number = collection.numbers[id] { return number }
        if constantFloatingValue(id) != nil { return collection.numbers[id] }
        if image.imports[id] == "___kCFBooleanTrue" { return 1 }
        if image.imports[id] == "___kCFBooleanFalse" { return 0 }
        guard let section = image.sections["__objc_intobj"], id >= section.address,
              id <= section.address + section.size - 24, (id-section.address)%24 == 0 else { return nil }
        return try image.load(id+16)
    }
    // Named UIKit colors keep their name for SwiftUI display. Materialize
    // components for graphics calls without replacing the original object.
    private func colorComponents(_ ref:Int) -> [Double]? {
        if let rgba = collection.rgba[ref] { return rgba }
        guard namedColors.contains(ref) else { return nil }
        switch type(ref) {
        case "clearColor": return [0,0,0,0]
        case "blackColor": return [0,0,0,1]
        case "whiteColor": return [1,1,1,1]
        case "blueColor": return [0,0,1,1]
        case "redColor": return [1,0,0,1]
        case "greenColor": return [0,1,0,1]
        case "cyanColor": return [0,1,1,1]
        case "magentaColor": return [1,0,1,1]
        case "yellowColor": return [1,1,0,1]
        case "grayColor": return [0.5,0.5,0.5,1]
        case "darkGrayColor": return [1.0/3,1.0/3,1.0/3,1]
        case "lightGrayColor": return [2.0/3,2.0/3,2.0/3,1]
        case "orangeColor": return [1,0.5,0,1]
        case "purpleColor": return [0.5,0,0.5,1]
        default: return nil
        }
    }
    private static let screenTraits = [
        "horizontalSizeClass":1, "verticalSizeClass":2, "userInterfaceIdiom":1,
        "userInterfaceStyle":1, "layoutDirection":0, "accessibilityContrast":0,
        "displayGamut":1, "displayScale":Int(Double(3).bitPattern),
        "forceTouchCapability":1, "legibilityWeight":0, "userInterfaceLevel":0
    ]
    private static let unspecifiedTraits = [
        "userInterfaceIdiom":-1, "layoutDirection":-1, "accessibilityContrast":-1, "displayGamut":-1,
        "legibilityWeight":-1, "userInterfaceLevel":-1
    ]

    private func removeGuestCacheCost(_ cache:Int,_ key:String) {
        if let cost = collection.cacheCosts[cache]?.removeValue(forKey:key) {
            attributes[cache,default:[:]]["cacheCost",default:0] -= cost
        }
    }

    private func trimGuestCache(_ cache:Int,adding cost:Int = 0) {
        let count = attributes[cache]?["countLimit"] ?? 0
        let limit = attributes[cache]?["totalCostLimit"] ?? 0
        let remaining = (limit > 0 ? limit : Int.max) - cost
        // Evict only cache entries, never the guest objects themselves.
        while (count > 0 && (collection.cacheCosts[cache]?.count ?? 0) > count)
                || (attributes[cache]?["cacheCost"] ?? 0) > remaining {
            guard let key = collection.cacheCosts[cache]?.first?.key else { break }
            removeGuestCacheCost(cache,key)
            collection.dictionaries[cache]?[key] = nil
        }
    }

    // An NSString literal can have a bind at its first word. That bind is
    // the class of every such object. Only a linked key uses the symbol itself.
    func guestStringKey(_ ref:Int) throws -> String {
        guard let symbol = image.imports[ref] else { return try text(ref) }
        if let section = image.sections["__cfstring"], ref >= section.address,
           ref-section.address < section.size, (ref-section.address) % 32 == 0 {
            return try text(ref)
        }
        // Framework literals may live outside the main image's sections.
        if symbol == "___CFConstantStringClassReference" { return try text(ref) }
        return symbol
    }

    private func notificationKey(_ ref:Int) throws -> (name:String,symbol:String?) {
        let key = try guestStringKey(ref)
        if image.imports[ref] == key, key.hasPrefix("_"), key.hasSuffix("Notification") {
            return (String(key.dropFirst()),key)
        }
        return (key,nil)
    }

    func foundation(_ selector:String, _ object:Int, _ kind:String, _ arg:Int) throws -> Bool {
        if kind == "UIActivityIndicatorView", objects[object] != nil,
           try activityIndicator(selector,object,arg) { return true }
        // Foundation collections allocate in the guest heap. A zone argument
        // does not change the contents or mutability of the returned copy.
        if selector == "mutableCopyWithZone:",
           ["NSArray","NSMutableArray","NSDictionary","NSMutableDictionary",
            "NSSet","NSMutableSet","NSCountedSet","NSString","NSMutableString"].contains(kind) {
            return try foundation("mutableCopy",object,kind,0)
        }
        if kind == "GuestAppearanceProxy" || (kind == "UIView" && selector == "appearance") {
            if try appearanceCall(selector,object,arg) { return true }
        }
        if try textInputCall(selector,object,kind,arg) { return true }
        if selector == "hash", kind == "NSString" || kind == "NSMutableString" ||
           kind == "NSAttributedString" || kind == "NSMutableAttributedString" {
            cpu.x[0] = try text(object).hashValue
            return true
        }
        if kind == "UILabel" || kind == "UIButton" || kind == "NSAttributedString" || kind == "NSMutableAttributedString",
           try attributedText(selector,object,kind,arg) { return true }
        if kind != "UIColor", namedColors.contains(object),
           selector == "CGColor" || selector == "colorWithAlphaComponent:" || selector == "getRed:green:blue:alpha:" ||
           selector == "copy" || selector == "copyWithZone:" || selector == "resolvedColorWithTraitCollection:" {
            return try foundation(selector,object,"UIColor",arg)
        }
        if kind == "UIFont", try fontMetricCall(selector,object,arg) { return true }
        if kind == "UIFont" || kind == "UIFontDescriptor" {
            if try fontDescriptorCall(selector,object,kind,arg) { return true }
        }
        if kind == "NSParagraphStyle" || kind == "NSMutableParagraphStyle",
           try paragraphStyleCall(selector,object,kind,arg) { return true }
        if kind == "NSNumberFormatter" {
            return try numberFormatterCall(selector,object,arg)
        }
        if kind == "NSCharacterSet" || kind == "NSMutableCharacterSet" {
            let standard:CharacterSet?
            switch selector {
            case "URLQueryAllowedCharacterSet": standard = .urlQueryAllowed
            case "URLPathAllowedCharacterSet": standard = .urlPathAllowed
            case "URLFragmentAllowedCharacterSet": standard = .urlFragmentAllowed
            case "URLHostAllowedCharacterSet": standard = .urlHostAllowed
            case "URLUserAllowedCharacterSet": standard = .urlUserAllowed
            case "URLPasswordAllowedCharacterSet": standard = .urlPasswordAllowed
            case "whitespaceAndNewlineCharacterSet": standard = .whitespacesAndNewlines
            case "whitespaceCharacterSet": standard = .whitespaces
            case "newlineCharacterSet": standard = .newlines
            case "decimalDigitCharacterSet": standard = .decimalDigits
            case "letterCharacterSet": standard = .letters
            case "punctuationCharacterSet": standard = .punctuationCharacters
            case "symbolCharacterSet": standard = .symbols
            case "controlCharacterSet": standard = .controlCharacters
            case "nonBaseCharacterSet": standard = .nonBaseCharacters
            case "illegalCharacterSet": standard = .illegalCharacters
            case "lowercaseLetterCharacterSet": standard = .lowercaseLetters
            case "uppercaseLetterCharacterSet": standard = .uppercaseLetters
            case "formUnionWithCharacterSet:", "formIntersectionWithCharacterSet:":
                guard kind == "NSMutableCharacterSet", let rhs = collection.characterSets[arg] else {
                    throw Stop("文字集合の演算に必要な値がありません")
                }
                var result = collection.characterSets[object] ?? CharacterSet()
                if selector == "formUnionWithCharacterSet:" { result.formUnion(rhs) }
                else { result.formIntersection(rhs) }
                collection.characterSets[object] = result
                cpu.x[0] = 0
                return true
            case "characterIsMember:","longCharacterIsMember:":
                guard let value = UInt32(exactly:arg), let scalar = Unicode.Scalar(value) else {
                    cpu.x[0] = 0
                    return true
                }
                cpu.x[0] = collection.characterSets[object]?.contains(scalar) == true ? 1 : 0
                return true
            default: standard = nil
            }
            if let standard {
                let id = try make(kind)
                collection.characterSets[id] = standard
                cpu.x[0] = id
                return true
            }
        }
        if kind.hasPrefix("NSManaged") || kind.hasPrefix("NSPersistent") || kind == "NSFetchRequest" || kind == "NSEntityDescription" {
            if try managedMessage(selector,object,kind,arg) { return true }
        }
        if selector == "isEqual:" || selector == "hash", kind == "UIColor" || namedColors.contains(object) {
            // Keep dynamic providers opaque. Comparing them must not execute
            // guest code or change the hash when the trait collection changes.
            if namedColors.contains(object) {
                let name = type(object)
                cpu.x[0] = selector == "hash" ? name.hashValue : (namedColors.contains(arg) && name == type(arg) ? 1 : 0)
            } else if let rgba = collection.rgba[object], attributes[object]?["provider"] == nil {
                let same = type(arg) != "CGColor" && attributes[arg]?["provider"] == nil && collection.rgba[arg] == rgba
                cpu.x[0] = selector == "hash" ? rgba.hashValue : (same ? 1 : 0)
            } else {
                cpu.x[0] = selector == "hash" ? object : (object == arg ? 1 : 0)
            }
            return true
        }
        if kind == "UNUserNotificationCenter" || kind == "UNNotificationSettings" {
            if try notificationSettingsCall(selector,object,kind,arg) { return true }
        }
        if kind == "UITouch" || (kind.hasPrefix("UI") && kind.hasSuffix("GestureRecognizer")),
           try gestureMessage(selector,object,arg) { return true }
        if kind == "UIScrollView" || kind == "UICollectionView" || kind == "UITableView" {
            if try scrollMessage(selector,object,arg) { return true }
        }
        if kind == "UICollectionViewLayoutAttributes", itemLayoutValue(object,selector) { return true }
        if kind == "UICollectionView", try collectionViewMessage(selector,object,arg) { return true }
        if kind == "NSIndexPath" || kind == "UICollectionViewCell" || kind == "UICollectionReusableView" {
            if try collectionElementMessage(selector,object,kind,arg) { return true }
        }
        if kind.hasPrefix("NSCollectionLayout") || kind == "UICollectionViewCompositionalLayout",
           try compositionalLayoutMessage(selector,object,kind,arg) { return true }
        if kind == "UICollectionViewFlowLayout" || kind == "UICollectionViewCompositionalLayout",
           try flowLayoutMessage(selector,object,arg) { return true }
        if kind == "UIView", try viewAnimation(selector,arg) { return true }
        if kind == "NSDataAsset", try dataAssetMessage(selector,object,arg) { return true }
        if kind == "UIImage" || kind == "UIImageView" {
            if try pictureCall(selector,object,kind,arg) { return true }
        }
        if kind.hasPrefix("UIGraphics") || kind == "UIImage" ||
           ((kind == "UIColor" || kind.hasSuffix("Color")) && ["setFill","setStroke","set"].contains(selector)) {
            if try graphicsCall(selector,object,kind,arg) { return true }
        }
        if kind == "NSKeyedArchiver" || kind == "NSKeyedUnarchiver" {
            return try archiveCall(selector,object,kind,arg)
        }
        if kind.hasPrefix("MP"), try remoteCommand(selector,object,kind,arg) { return true }
        if kind == "AVRouteDetector" || kind.hasPrefix("AVAudioSession"), try audioCall(selector,object,kind,arg) { return true }
        if kind == "AVPlayer" || kind == "AVPlayerItem" || kind == "AVAsset" || kind == "AVURLAsset" || kind == "AVPlayerLayer" {
            if try videoCall(selector,object,kind,arg) { return true }
            if kind == "AVPlayerLayer" { return try foundation(selector,object,"CALayer",arg) }
        }
        if Self.observationCalls.contains(selector) {
            try observationCall(selector,object,arg)
            return true
        }
        if kind.hasPrefix("UI") && (kind.hasSuffix("ViewController") || kind == "UINavigationController" ||
            kind == "UINavigationBar" || kind == "UIToolbar" || kind == "UIScreenEdgePanGestureRecognizer" ||
            kind == "UITabBarController" || kind == "UINavigationItem" || kind == "UIBarButtonItem") {
            if try navigationMessage(selector,object,kind,arg) { return true }
        }
        if kind == "NSLayoutDimension" || kind == "NSLayoutXAxisAnchor" || kind == "NSLayoutYAxisAnchor" {
            if try anchorCall(selector,object,kind,arg) { return true }
        }
        if kind == "NSLayoutConstraint", try constraintMessage(selector,object,arg) { return true }
        if Self.layoutSelectors.contains(selector), try layoutMessage(selector,object,kind,arg) { return true }
        if kind == "UIBezierPath", try bezierCall(selector,object,arg) { return true }
        if kind == "CATransaction", try transactionCall(selector,arg) { return true }
        if kind == "CAMediaTimingFunction" || kind == "CAAnimation" || kind == "CAPropertyAnimation" || kind == "CABasicAnimation" {
            if try animationCall(selector,object,kind,arg) { return true }
        }
        if kind == "CAShapeLayer" || kind == "CAGradientLayer" || kind == "CALayer" {
            if try layerCall(selector,object,kind,arg) { return true }
            if kind != "CALayer" { return try foundation(selector,object,"CALayer",arg) }
        }
        if kind == "NSTimer" || kind == "NSRunLoop", try timerCall(selector,object,kind,arg) { return true }
        if kind == "NSURLRequest" || kind == "NSMutableURLRequest" || kind == "NSURLProtocol" {
            if try requestCall(selector,object,kind,arg) { return true }
        }
        if kind == "NSURLComponents" || kind == "NSURLQueryItem" {
            return try componentCall(selector,object,kind,arg)
        }
        // The guest has no store account or payment capability. Its observers
        // see only this run's empty queue. Never submit a host transaction.
        if kind == "SKPaymentQueue" {
            switch selector {
            case "defaultQueue":
                if paymentQueue == 0 { paymentQueue = try make(kind) }
                cpu.x[0] = paymentQueue
            case "canMakePayments","storefront": cpu.x[0] = 0
            case "addTransactionObserver:":
                guard arg != 0 else { throw Stop("購入キューの監視先がありません") }
                if !transactionObservers.contains(arg) {
                    guard transactionObservers.count < 256 else { throw Stop("購入キューの監視先の上限") }
                    transactionObservers.append(arg)
                }
                cpu.x[0] = 0
            case "removeTransactionObserver:":
                transactionObservers.removeAll { $0 == arg }
                cpu.x[0] = 0
            case "transactions","transactionObservers":
                let snapshot = try make("NSArray")
                collection.arrays[snapshot] = selector == "transactions" ? [] : transactionObservers
                cpu.x[0] = snapshot
            default: return false
            }
            return true
        }
        if kind == "AVAssetDownloadURLSession", try assetDownloadCall(selector,object,arg) { return true }
        if kind == "NSURLSessionDataTask" || kind == "NSURLSessionTask" || (kind == "NSURLSession" && selector.hasPrefix("dataTask")) {
            if try dataTaskCall(selector,object,kind,arg) { return true }
        }
        if kind == "NSURLSession" || kind == "NSURLResponse" || kind == "NSHTTPURLResponse" {
            if try urlSessionCall(selector,object,kind,arg) { return true }
        }
        if kind == "NSURLSessionConfiguration" { return try configurationCall(selector,object,arg) }
        if kind.hasPrefix("BG") || kind == "UIApplication", try backgroundCall(selector,object,kind,arg) { return true }
        let second = cpu.x[3]
        func classReference(_ item:Int) -> Bool {
            if classes[item] != nil { return true }
            guard image.imports[item]?.hasPrefix("_OBJC_CLASS_$_") == true else { return false }
            // A literal's first word can be an imported class pointer (isa).
            // The address of the literal itself still denotes an instance.
            for name in ["__objc_intobj","__objc_floatobj","__objc_doubleobj","__objc_arrayobj","__objc_dictobj","__cfstring"] {
                if let s = image.sections[name], item >= s.address, item < s.address + s.size { return false }
            }
            return true
        }
        func urlKey(_ id:Int) -> String {
            if let path = collection.filePaths[id] { return "file:" + path }
            if let url = collection.urls[id] { return "url:" + url.absoluteString }
            return "p" + String(id)
        }
        func key(_ id:Int) throws -> String {
            if objects[id] == "NSURL" { return urlKey(id) }
            // A fresh NSValue wrapping the same pointer must find the same
            // entry. The class name alone would merge unrelated objects.
            if objects[id] == "NSValue", let pointer = attributes[id]?["guestPointer"] {
                return "v" + String(pointer)
            }
            // Copying a global block preserves its identity. Its descriptor
            // and invoke fields are not an NSString buffer and length.
            if classReference(id) || isStableBlock(id) || objects[id] == "NSObject" {
                return "p" + String(id)
            }
            if let symbol = image.imports[id], let name = Self.changeKeys[symbol] { return "s"+name }
            if let data = collection.data[id], objects[id] == "NSData" || objects[id] == "NSMutableData" {
                guard data.count <= cpu.remainingTransfer else { throw Stop("データキーの上限") }
                cpu.remainingTransfer -= data.count
                if objects[id] == "NSMutableData", let pointer = attributes[id]?["bytes"] {
                    var latest = data
                    for i in latest.indices { latest[i] = UInt8(try cpu.read(pointer &+ i,1)) }
                    return "d"+latest.base64EncodedString()
                }
                return "d"+data.base64EncodedString()
            }
            if let number = try numberValue(id) { return "n" + String(number) }
            // Objects with identity semantics, in particular NSURLSessionTask,
            // must never be keyed by text(id)'s class-name fallback. Different
            // tasks can share a class, a URL and even a per-session identifier.
            if let kind = objects[id], ["NSURLSessionTask","NSURLSessionDataTask","NSURLSessionDownloadTask",
                                        "NSURLSessionUploadTask","AVAssetDownloadTask"].contains(kind) {
                return "p" + String(id)
            }
            if classIDs[type(id)] != nil || classes[id] != nil { return "p" + String(id) }
            return "s" + (try text(id))
        }
        func charge(_ n:Int) throws {
            guard (0...4096).contains(n), collection.entries + n <= cpu.objectLimit*8 else {
                throw Stop("コレクションの容量超過")
            }
            collection.entries += n
        }
        let readingJSON = kind == "NSJSONSerialization" && selector == "JSONObjectWithData:options:error:"
        let jsonFlags = readingJSON ? second : 0
        func property(_ value:Any?,_ depth:Int = 0) throws -> Int {
            guard let value else { return 0 }
            guard depth <= (readingJSON ? 64 : 20) else { throw Stop("データの階層上限") }
            if readingJSON && value is NSNull {
                if ui.nullObject == 0 { ui.nullObject = try make("NSNull") }
                return ui.nullObject
            }
            if let s = value as? String {
                let id = try make(jsonFlags & 2 != 0 ? "NSMutableString" : "NSString")
                stringValues[id] = s
                return id
            }
            if let number = value as? NSNumber {
                let id = try make("NSNumber")
                collection.numbers[id] = number.intValue
                let code = UInt8(bitPattern:number.objCType.pointee)
                collection.numberTypes[id] = code
                if code == 99 && (number.intValue == 0 || number.intValue == 1) { attributes[id,default:[:]]["boolean"] = 1 }
                if code == 100 || code == 102 { collection.floating[id] = number.doubleValue }
                return id
            }
            if let bytes = value as? Data {
                let ref = try make("NSData")
                collection.data[ref] = bytes
                return ref
            }
            if let date = value as? Date {
                let ref = try make("NSDate")
                collection.dates[ref] = date.timeIntervalSinceReferenceDate
                return ref
            }
            if let array = value as? [Any] {
                try charge(array.count)
                let id = try make(jsonFlags & 1 != 0 ? "NSMutableArray" : "NSArray")
                let list = try array.map { try property($0,depth+1) }
                collection.arrays[id] = list
                return id
            }
            if let dict = value as? [String:Any] {
                try charge(dict.count)
                let id = try make(jsonFlags & 1 != 0 ? "NSMutableDictionary" : "NSDictionary")
                collection.dictionaries[id] = [:]
                for (name,item) in dict {
                    let ref = try property(item,depth+1)
                    collection.dictionaries[id,default:[:]]["s"+name] = ref
                }
                return id
            }
            throw Stop("未対応の Info.plist 値")
        }
        if readingJSON {
            guard jsonFlags & ~7 == 0, var bytes = collection.data[arg],
                  bytes.count <= 1 << 20, bytes.count <= cpu.remainingTransfer else {
                throw Stop("JSON の入力サイズまたは読取オプションが未対応です")
            }
            cpu.remainingTransfer -= bytes.count
            if type(arg) == "NSMutableData", let base = attributes[arg]?["bytes"] {
                for i in bytes.indices { bytes[i] = UInt8(try cpu.read(base &+ i,1)) }
            }
            let decoded:Any
            do {
                decoded = try JSONSerialization.jsonObject(with:bytes,options:jsonFlags & 4 == 0 ? [] : .fragmentsAllowed)
            } catch {
                try reportCocoaError(cpu.x[4],code:3840)
                return true
            }
            cpu.x[0] = try property(decoded)
            return true
        }
        func setKey(_ item:Int) throws -> String {
            // A class object can have the same type name as a string instance.
            if classReference(item) { return "p" + String(item) }
            if type(item) == "NSString" { return "s" + (try text(item)) }
            if let number = try numberValue(item) { return "n" + String(number) }
            return "p" + String(item)
        }
        func elements(_ ref:Int) throws -> [Int] {
            if collection.arrays[ref] == nil, type(ref) == "NSConstantArray" {
                let saved = cpu.x[0]
                defer { cpu.x[0] = saved }
                _ = try foundation("count",ref,"NSConstantArray",0)
            }
            return collection.arrays[ref] ?? []
        }
        func fileURL(_ path:String) throws -> Int {
            guard path.hasPrefix("/App/") || path == "/App", path.utf8.count <= 4096,
                  !path.split(separator:"/").contains("..") else { throw Stop("ゲスト領域外のパス") }
            let url = try make("NSURL")
            collection.filePaths[url] = path
            return url
        }
        var comparisons = 16384
        func values(_ ref:Int) throws -> [String:Int] {
            if collection.dictionaries[ref] == nil, type(ref) == "NSConstantDictionary" {
                let saved = cpu.x[0]
                defer { cpu.x[0] = saved }
                _ = try foundation("count",ref,"NSConstantDictionary",0)
            }
            return collection.dictionaries[ref] ?? [:]
        }
        // Preserve the stored object for enumeration. Object-personality
        // maps compare keys by value, unlike pointer-personality maps.
        func mapKey(_ candidate:Int) throws -> String {
            let raw = String(candidate)
            guard candidate != 0, let entries = collection.dictionaries[object],
                  !entries.isEmpty, entries[raw] == nil,
                  (attributes[object]?["keys"] ?? 0) & 0xff00 == 0 else { return raw }
            guard entries.count <= 16384 else { throw Stop("NSMapTable の比較上限") }
            let name = type(candidate)
            let cls = classIDs[name]
            let imp = try cls.flatMap { try inheritedMethod($0,"isEqual:",isClass:false) }
            for key in entries.keys {
                guard let stored = Int(key), stored != 0 else { continue }
                if let imp, objects[candidate] != nil, type(stored) == name {
                    if try runBlockHelper(imp,stored,registerSelector("isEqual:"),candidate) & 1 != 0 { return key }
                } else if name == "NSValue", let pointer = attributes[candidate]?["guestPointer"] {
                    if attributes[stored]?["guestPointer"] == pointer { return key }
                } else if cls == nil && name != "?", try equal(stored,candidate) {
                    return key
                }
            }
            return raw
        }
        func equal(_ a:Int,_ b:Int,_ depth:Int = 0) throws -> Bool {
            guard comparisons > 0, depth < 32 else { throw Stop("コレクションの比較上限") }
            comparisons -= 1
            if a == b { return true }
            if a == 0 || b == 0 { return false }
            let left = type(a), right = type(b)
            if left == "NSURL", right == "NSURL" { return urlKey(a) == urlKey(b) }
            if left == "NSString" || left == "NSMutableString", right == "NSString" || right == "NSMutableString" {
                return try text(a) == text(b)
            }
            if left == "NSAttributedString" || left == "NSMutableAttributedString",
               right == "NSAttributedString" || right == "NSMutableAttributedString" {
                return try equalAttributed(a,b) { try equal($0,$1,depth+1) }
            }
            if let number = try numberValue(a) { return try numberValue(b) == number }
            if let x = collection.data[a], let y = collection.data[b] {
                guard x.count == y.count else { return false }
                // A guest can modify mutableBytes after obtaining its address.
                let first = left == "NSMutableData" ? attributes[a]?["bytes"] : nil
                let second = right == "NSMutableData" ? attributes[b]?["bytes"] : nil
                if first == nil && second == nil { return x == y }
                guard x.count <= cpu.remainingTransfer else { throw Stop("可変データの比較上限") }
                cpu.remainingTransfer -= x.count
                for i in 0..<x.count {
                    let lhs = try first.map { UInt8(try cpu.read($0 &+ i,1)) } ?? x[x.startIndex+i]
                    let rhs = try second.map { UInt8(try cpu.read($0 &+ i,1)) } ?? y[y.startIndex+i]
                    if lhs != rhs { return false }
                }
                return true
            }
            let dict = ["NSDictionary","NSMutableDictionary","NSConstantDictionary"]
            if left == "NSError", right == "NSError" {
                guard let first = attributes[a], let second = attributes[b],
                      let code = first["code"], code == second["code"],
                      let da = first["domain"], let db = second["domain"], try equal(da,db,depth+1) else { return false }
                let x = first["userInfo"] ?? 0, y = second["userInfo"] ?? 0
                if x == y { return true }
                if x == 0 || y == 0 {
                    let info = x == 0 ? y : x
                    guard dict.contains(type(info)) else { return false }
                    return try values(info).isEmpty
                }
                return try equal(x,y,depth+1)
            }
            if dict.contains(left), dict.contains(right) {
                let first = try values(a), second = try values(b)
                guard first.count == second.count else { return false }
                for (k,v) in first {
                    guard let other = second[k], try equal(v,other,depth+1) else { return false }
                }
                return true
            }
            let list = ["NSArray","NSMutableArray","NSConstantArray"]
            if list.contains(left), list.contains(right) {
                let first = try elements(a), second = try elements(b)
                guard first.count == second.count else { return false }
                for (v,w) in zip(first,second) {
                    if try !equal(v,w,depth+1) { return false }
                }
                return true
            }
            return false
        }
        // A large guest can accumulate one full permitted HTTP response.
        // Retain the shared transfer budget across all buffers and requests.
        let mutableDataLimit = cpu.heapLimit >= 64<<20 ? httpResponseLimit : 1<<20
        switch (kind,selector) {
        case ("NSData","isEqualToData:"), ("NSMutableData","isEqualToData:"),
             ("NSData","isEqual:"), ("NSMutableData","isEqual:"):
            cpu.x[0] = try equal(object,arg) ? 1 : 0
        case ("NSData","init"), ("NSMutableData","init"):
            collection.data[object] = Data()
            attributes[object]?["bytes"] = nil
            cpu.x[0] = object
        case ("NSMutableData","dataWithLength:"), ("NSMutableData","initWithLength:"),
             ("NSMutableData","dataWithCapacity:"), ("NSMutableData","initWithCapacity:"), ("NSMutableData","data"):
            let size = selector.hasSuffix("Length:") ? arg : 0
            guard (0...mutableDataLimit).contains(size), size <= cpu.remainingTransfer else { throw Stop("可変データの上限") }
            cpu.remainingTransfer -= size
            let value = try selector.hasPrefix("init") ? object : make(kind)
            collection.data[value] = Data(count:size)
            cpu.x[0] = value
        case ("NSData","enumerateByteRangesUsingBlock:"), ("NSMutableData","enumerateByteRangesUsingBlock:"):
            guard arg != 0, let bytes = collection.data[object] else { throw Stop("データまたはバイト列挙ブロックがありません") }
            // Our backing storage is contiguous. Pass the guest pointer and the
            // NSRange (x2,x3) by value, followed by the caller's BOOL *stop.
            if !bytes.isEmpty {
                let entry = try cpu.read(arg &+ 16,8)
                _ = try foundation("bytes",object,"NSData",0)
                let ptr = cpu.x[0], stop = try cpu.reserve(1)
                defer { try? cpu.release(stop) }
                try cpu.write(stop,0,1)
                try runBlockHelper(entry,arg,ptr,0,bytes.count,stop)
            }
            cpu.x[0] = 0
        case ("NSMutableData","mutableBytes"), ("NSMutableData","bytes"), ("NSMutableData","length"):
            return try foundation(selector == "mutableBytes" ? "bytes" : selector,object,"NSData",arg)
        case ("NSMutableData",_):
            guard var bytes = collection.data[object] else { return false }
            if let base = attributes[object]?["bytes"] {
                guard bytes.count <= cpu.remainingTransfer else { throw Stop("可変データの転送上限") }
                cpu.remainingTransfer -= bytes.count
                for i in bytes.indices { bytes[i] = UInt8(try cpu.read(base &+ i,1)) }
                collection.data[object] = bytes
            }
            switch selector {
            case "setLength:", "increaseLengthBy:":
                guard (0...mutableDataLimit).contains(arg) else { throw Stop("可変データの上限") }
                let count = selector == "setLength:" ? arg : bytes.count+arg
                let growth = max(0,count-bytes.count)
                guard count <= mutableDataLimit, growth <= cpu.remainingTransfer else { throw Stop("可変データの上限") }
                cpu.remainingTransfer -= growth
                bytes.count = count
            case "appendData:", "setData:":
                guard var source = collection.data[arg] else { throw Stop("未知の NSData") }
                let prefix = selector == "appendData:" ? bytes.count : 0
                guard source.count <= mutableDataLimit-prefix, source.count <= cpu.remainingTransfer else {
                    throw Stop("可変データの上限")
                }
                cpu.remainingTransfer -= source.count
                // mutableBytes may have changed since the last Objective-C call.
                if arg != object, type(arg) == "NSMutableData", let base = attributes[arg]?["bytes"] {
                    for i in source.indices { source[i] = UInt8(try cpu.read(base &+ i,1)) }
                    collection.data[arg] = source
                }
                if selector == "appendData:" { bytes.append(source) } else { bytes = source }
            case "appendBytes:length:":
                guard second >= 0, second <= min(cpu.remainingTransfer,mutableDataLimit-bytes.count) else { throw Stop("可変データの上限") }
                cpu.remainingTransfer -= second
                for i in 0..<second { bytes.append(UInt8(try cpu.read(arg &+ i,1))) }
            case "copy","copyWithZone:","mutableCopy","mutableCopyWithZone:":
                let copy = try make(selector.hasPrefix("mutable") ? kind : "NSData")
                collection.data[copy] = bytes
                cpu.x[0] = copy
                return true
            default: return try foundation(selector,object,"NSData",arg)
            }
            attributes[object]?["bytes"] = nil
            collection.data[object] = bytes
        case ("NSDictionary","writeToFile:atomically:"), ("NSMutableDictionary","writeToFile:atomically:"),
             ("NSDictionary","writeToURL:atomically:"), ("NSMutableDictionary","writeToURL:atomically:"),
             ("NSArray","writeToFile:atomically:"), ("NSMutableArray","writeToFile:atomically:"),
             ("NSArray","writeToURL:atomically:"), ("NSMutableArray","writeToURL:atomically:"):
            let path = try selector.hasPrefix("writeToURL") ? collection.filePaths[arg] : text(arg)
            cpu.x[0] = writeGuestPlist(object,to:path) ? 1 : 0
        case ("NSDictionary","dictionaryWithContentsOfURL:"), ("NSMutableDictionary","dictionaryWithContentsOfURL:"),
             ("NSDictionary","dictionaryWithContentsOfFile:"), ("NSMutableDictionary","dictionaryWithContentsOfFile:"),
             ("NSDictionary","initWithContentsOfURL:"), ("NSMutableDictionary","initWithContentsOfURL:"),
             ("NSDictionary","initWithContentsOfFile:"), ("NSMutableDictionary","initWithContentsOfFile:"):
            let path = try selector.hasSuffix("URL:") ? collection.filePaths[arg] : text(arg)
            guard let path, path.hasPrefix("/App/"), !path.split(separator:"/").contains(".."),
                  let bytes = collection.files[path], bytes.count <= 4<<20,
                  let dict = try? PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:Any] else {
                cpu.x[0] = 0
                return true
            }
            try charge(dict.count)
            var values = [String:Int]()
            for (name,value) in dict { values["s"+name] = try property(value,1) }
            let ref = try selector.hasPrefix("init") ? object : make(kind)
            collection.dictionaries[ref] = values
            cpu.x[0] = ref
        case ("NSData","initWithContentsOfFile:"), ("NSData","dataWithContentsOfFile:"),
             ("NSData","initWithContentsOfURL:"), ("NSData","dataWithContentsOfURL:"),
             ("NSData","initWithContentsOfURL:options:error:"), ("NSData","dataWithContentsOfURL:options:error:"),
             ("NSData","initWithContentsOfFile:options:error:"), ("NSData","dataWithContentsOfFile:options:error:"):
            let withOptions = selector.hasSuffix("options:error:")
            let path = try selector.contains("URL:") ? collection.filePaths[arg] : text(arg)
            guard let path, path.hasPrefix("/App/"), !path.split(separator:"/").contains("..") else {
                throw Stop("ゲスト領域外の読み込み")
            }
            // The guest already owns the bytes. Never map a host file.
            if withOptions && second & ~3 != 0 { try reportCocoaError(cpu.x[4],code:3328); return true }
            guard let bytes = collection.files[path] else {
                try reportCocoaError(withOptions ? cpu.x[4] : 0,code:260)
                return true
            }
            let result = try selector.hasPrefix("init") ? object : make("NSData")
            collection.data[result] = bytes
            cpu.x[0] = result
        case ("NSData","dataWithBytesNoCopy:length:freeWhenDone:"), ("NSData","initWithBytesNoCopy:length:freeWhenDone:"),
             ("NSData","dataWithBytes:length:"), ("NSData","initWithBytes:length:"):
            guard (0...1048576).contains(second), second <= cpu.remainingTransfer else { throw Stop("NSData 上限") }
            cpu.remainingTransfer -= second
            let result = try selector.hasPrefix("init") ? object : make("NSData")
            collection.data[result] = try Data((0..<second).map { UInt8(try cpu.read(arg &+ $0,1)) })
            if selector.contains("NoCopy") {
                attributes[result,default:[:]]["bytes"] = arg
            }
            cpu.x[0] = result
        case ("NSData","base64EncodedStringWithOptions:"), ("NSData","base64EncodedDataWithOptions:"):
            guard let bytes = collection.data[object], arg & ~0x33 == 0, bytes.count <= cpu.remainingTransfer else {
                throw Stop("Base64 のオプションまたはサイズが無効です")
            }
            let encoded = bytes.base64EncodedData(options:.init(rawValue:UInt(arg)))
            guard encoded.count <= cpu.remainingTransfer else { throw Stop("Base64 転送上限") }
            cpu.remainingTransfer -= encoded.count
            if selector == "base64EncodedStringWithOptions:" {
                cpu.x[0] = try property(String(decoding:encoded,as:UTF8.self))
            } else {
                let id = try make("NSData")
                collection.data[id] = encoded
                cpu.x[0] = id
            }
        case ("NSData","data"):
            cpu.x[0] = try make(kind)
            collection.data[cpu.x[0]] = Data()
        case ("NSData","copy"), ("NSData","copyWithZone:"): cpu.x[0] = object
        case ("NSData","bytes"):
            guard let bytes = collection.data[object] else { throw Stop("未知の NSData") }
            if let address = attributes[object]?["bytes"] { cpu.x[0] = address; return true }
            let address = try cpu.reserve(bytes.count)
            for (i,c) in bytes.enumerated() { try cpu.write(address+i,Int(c),1) }
            attributes[object,default:[:]]["bytes"] = address
            cpu.x[0] = address
        case ("NSData","length"):
            guard let bytes = collection.data[object] else { throw Stop("未知の NSData") }
            cpu.x[0] = bytes.count
        case ("NSData","writeToURL:options:error:"):
            try writeGuestData(object,to:arg,options:second,error:cpu.x[4])
        case ("NSData","writeToFile:atomically:"), ("NSData","writeToURL:atomically:"):
            let path = try selector.hasPrefix("writeToURL") ? collection.filePaths[arg] : text(arg)
            guard let path, let bytes = collection.data[object], path.hasPrefix("/App/"),
                  !path.split(separator:"/").contains(".."), !collection.directories.contains(path),
                  collection.directories.contains((path as NSString).deletingLastPathComponent) else {
                cpu.x[0] = 0
                return true
            }
            cpu.x[0] = collection.storeFile(bytes,at:path) ? 1 : 0
        case ("NSIndexSet","indexSetWithIndexesInRange:"), ("NSMutableIndexSet","indexSetWithIndexesInRange:"),
             ("NSIndexSet","indexSetWithIndex:"), ("NSMutableIndexSet","indexSetWithIndex:"),
             ("NSIndexSet","indexSet"), ("NSMutableIndexSet","indexSet"):
            let id = try make(kind)
            let start = selector == "indexSet" ? 0 : arg
            let count = selector == "indexSet" ? 0 : (selector.hasSuffix("Range:") ? second : 1)
            guard start >= 0, count >= 0, start <= Int.max-count else { throw Stop("IndexSet 範囲外") }
            collection.indexSets[id] = IndexSet(integersIn:start..<(start+count))
            cpu.x[0] = id
        case ("NSMutableIndexSet","addIndex:"), ("NSMutableIndexSet","removeIndex:"),
             ("NSMutableIndexSet","addIndexesInRange:"), ("NSMutableIndexSet","removeIndexesInRange:"):
            let count = selector.hasSuffix("Range:") ? second : 1
            guard arg >= 0, count >= 0, arg <= Int.max-count else { throw Stop("IndexSet 範囲外") }
            let range = arg..<(arg+count)
            if selector.hasPrefix("add") { collection.indexSets[object,default:IndexSet()].insert(integersIn:range) }
            else { collection.indexSets[object]?.remove(integersIn:range) }
        case ("NSMutableIndexSet","removeAllIndexes"):
            collection.indexSets[object] = IndexSet()
        case ("NSMutableIndexSet","addIndexes:"), ("NSMutableIndexSet","removeIndexes:"):
            guard ["NSIndexSet","NSMutableIndexSet"].contains(type(arg)) else { throw Stop("IndexSet が必要です") }
            let other = collection.indexSets[arg] ?? IndexSet()
            if selector == "addIndexes:" { collection.indexSets[object,default:IndexSet()].formUnion(other) }
            else { collection.indexSets[object]?.subtract(other) }
        case ("NSIndexSet","enumerateIndexesUsingBlock:"), ("NSMutableIndexSet","enumerateIndexesUsingBlock:"),
             ("NSIndexSet","enumerateIndexesWithOptions:usingBlock:"), ("NSMutableIndexSet","enumerateIndexesWithOptions:usingBlock:"),
             ("NSIndexSet","enumerateRangesUsingBlock:"), ("NSMutableIndexSet","enumerateRangesUsingBlock:"),
             ("NSIndexSet","enumerateRangesWithOptions:usingBlock:"), ("NSMutableIndexSet","enumerateRangesWithOptions:usingBlock:"):
            let simple = selector.hasSuffix("UsingBlock:"), ranges = selector.hasPrefix("enumerateRanges")
            let block = simple ? arg : cpu.x[3], options = simple ? 0 : arg
            let indexes = collection.indexSets[object] ?? IndexSet()
            guard block != 0, options & ~3 == 0,
                  (ranges ? indexes.rangeView.count : indexes.count) <= 16384 else {
                throw Stop("IndexSet の列挙条件または要素数の上限")
            }
            guard !indexes.isEmpty else { return true }
            let entry = try cpu.read(block &+ 16,8), stop = try cpu.reserve(1)
            guard entry != 0 else { throw Stop("IndexSet の列挙ブロックが不正です") }
            try cpu.write(stop,0,1)
            let ordered = ranges ? Array(indexes.rangeView) : indexes.map { $0..<($0+1) }
            for i in ordered.indices {
                let range = ordered[options & 2 == 0 ? i : ordered.count-1-i]
                if ranges { try runBlockHelper(entry,block,range.lowerBound,range.count,stop) }
                else { try runBlockHelper(entry,block,range.lowerBound,stop) }
                if try cpu.read(stop,1) != 0 { break }
            }
        case ("NSIndexSet","containsIndex:"), ("NSMutableIndexSet","containsIndex:"):
            cpu.x[0] = collection.indexSets[object]?.contains(arg) == true ? 1 : 0
        case ("NSIndexSet","count"), ("NSMutableIndexSet","count"): cpu.x[0] = collection.indexSets[object]?.count ?? 0
        case ("NSIndexSet","indexGreaterThanIndex:"), ("NSMutableIndexSet","indexGreaterThanIndex:"),
             ("NSIndexSet","indexGreaterThanOrEqualToIndex:"), ("NSMutableIndexSet","indexGreaterThanOrEqualToIndex:"),
             ("NSIndexSet","indexLessThanIndex:"), ("NSMutableIndexSet","indexLessThanIndex:"),
             ("NSIndexSet","indexLessThanOrEqualToIndex:"), ("NSMutableIndexSet","indexLessThanOrEqualToIndex:"):
            let indexes = collection.indexSets[object] ?? IndexSet()
            let inclusive = selector.contains("OrEqual")
            if arg < 0 { cpu.x[0] = NSNotFound }
            else if selector.hasPrefix("indexGreater") {
                if arg == NSNotFound { cpu.x[0] = NSNotFound }
                else {
                    let lower = inclusive ? arg : arg+1
                    let range = indexes.rangeView.first { $0.upperBound > lower }
                    cpu.x[0] = range.map { max(lower,$0.lowerBound) } ?? NSNotFound
                }
            } else {
                let upper = inclusive ? arg : arg-1
                let range = indexes.rangeView.last { $0.lowerBound <= upper }
                cpu.x[0] = range.map { min(upper,$0.upperBound-1) } ?? NSNotFound
            }
        case ("NSIndexSet","firstIndex"), ("NSMutableIndexSet","firstIndex"): cpu.x[0] = collection.indexSets[object]?.first ?? NSNotFound
        case ("NSIndexSet","lastIndex"), ("NSMutableIndexSet","lastIndex"): cpu.x[0] = collection.indexSets[object]?.last ?? NSNotFound
        case ("NSIndexSet","copy"), ("NSMutableIndexSet","copy"), ("NSIndexSet","copyWithZone:"), ("NSMutableIndexSet","copyWithZone:"),
             ("NSIndexSet","mutableCopy"), ("NSMutableIndexSet","mutableCopy"),
             ("NSIndexSet","mutableCopyWithZone:"), ("NSMutableIndexSet","mutableCopyWithZone:"):
            let id = try make(selector.hasPrefix("mutable") ? "NSMutableIndexSet" : "NSIndexSet")
            collection.indexSets[id] = collection.indexSets[object]
            cpu.x[0] = id
        case ("NSConstantArray",_):
            guard let table = image.sections["__objc_arrayobj"], object >= table.address,
                  object-table.address <= table.size-24, (object-table.address)%24 == 0 else { return false }
            if collection.arrays[object] == nil {
                let count = try image.load(object+8)
                try charge(count)
                let pointer = try image.load(object+16)
                collection.arrays[object] = try (0..<count).map { try image.load(pointer &+ ($0*8)) }
            }
            return try foundation(selector,object,"NSArray",arg)
        case ("NSConstantDictionary",_):
            guard let table = image.sections["__objc_dictobj"], object >= table.address,
                  object-table.address <= table.size-40, (object-table.address)%40 == 0 else { return false }
            if collection.dictionaries[object] == nil {
                let count = try image.load(object+8)
                try charge(count)
                let keys = try image.load(object+24), values = try image.load(object+32)
                collection.dictionaries[object] = [:]
                for i in 0..<count {
                    let keyID = try image.load(keys &+ i*8)
                    let k = try key(keyID)
                    originalKeys[object,default:[:]][k] = keyID
                    collection.dictionaries[object]?[k] = try image.load(values &+ i*8)
                }
            }
            return try foundation(selector,object,"NSDictionary",arg)
        case ("NSRegularExpression","initWithPattern:options:error:"),
             ("NSRegularExpression","regularExpressionWithPattern:options:error:"):
            let pattern = try text(arg)
            guard pattern.utf8.count <= 4096, collection.expressions.count < 256, (0...127).contains(second) else {
                throw Stop("正規表現の上限")
            }
            let reference = try selector.hasPrefix("init") ? object : make(kind)
            do {
                collection.expressions[reference] = try NSRegularExpression(pattern:pattern,options:.init(rawValue:UInt(second)))
                cpu.x[0] = reference
            } catch {
                if cpu.x[4] != 0 {
                    let failure = try make("NSError")
                    attributes[failure] = ["code":(error as NSError).code]
                    try cpu.write(cpu.x[4],failure,8)
                }
                cpu.x[0] = 0
            }
        case ("NSRegularExpression","pattern"): cpu.x[0] = try property(collection.expressions[object]?.pattern)
        case ("NSRegularExpression","copy"), ("NSRegularExpression","copyWithZone:"): cpu.x[0] = object
        case ("NSTextCheckingResult","numberOfRanges"), ("NSTextCheckingResult","range"),
             ("NSTextCheckingResult","rangeAtIndex:"):
            guard let ranges = collection.matches[object] else { throw Stop("一致結果がありません") }
            if selector == "numberOfRanges" { cpu.x[0] = ranges.count; return true }
            let index = selector == "range" ? 0 : arg
            guard ranges.indices.contains(index) else { throw Stop("キャプチャの範囲外") }
            cpu.x[0] = ranges[index].location
            cpu.x[1] = ranges[index].length
        case ("NSRegularExpression","matchesInString:options:range:"),
             ("NSRegularExpression","firstMatchInString:options:range:"),
             ("NSRegularExpression","numberOfMatchesInString:options:range:"),
             ("NSRegularExpression","rangeOfFirstMatchInString:options:range:"):
            let value = try text(arg)
            let r = NSRange(location:cpu.x[4],length:cpu.x[5])
            guard let expression = collection.expressions[object], r.location >= 0, r.length >= 0,
                  r.length <= 4096, r.location <= value.utf16.count-r.length, (0...31).contains(second) else { throw Stop("検索範囲外") }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.05
            var expired = false, first = NSRange(location:NSNotFound,length:0), count = 0
            let single = selector.hasPrefix("first")
            let onlyFirst = single || selector.hasPrefix("range")
            let collect = single || selector.hasPrefix("matches")
            var captures = [[NSRange]](), rangeCount = 0, overLimit = false
            expression.enumerateMatches(in:value,options:.init(rawValue:UInt(second)|1),range:r) { result,_,stop in
                if ProcessInfo.processInfo.systemUptime > deadline { expired = true; stop.pointee = true; return }
                guard let result else { return }
                if count == 0 { first = result.range }
                if collect {
                    guard count < 1024, result.numberOfRanges <= 4096 - rangeCount else {
                        overLimit = true; stop.pointee = true; return
                    }
                    rangeCount += result.numberOfRanges
                    captures.append((0..<result.numberOfRanges).map { result.range(at:$0) })
                }
                count += 1
                if onlyFirst { stop.pointee = true }
            }
            guard !expired else { throw Stop("正規表現の時間上限") }
            if collect {
                guard !overLimit else { throw Stop("正規表現の一致結果の上限") }
                try charge(rangeCount + captures.count)
                let results = try captures.map { ranges -> Int in
                    let ref = try make("NSTextCheckingResult")
                    collection.matches[ref] = ranges
                    return ref
                }
                if single { cpu.x[0] = results.first ?? 0 }
                else {
                    let array = try make("NSArray")
                    collection.arrays[array] = results
                    cpu.x[0] = array
                }
            } else {
                cpu.x[0] = onlyFirst ? first.location : count
                if onlyFirst { cpu.x[1] = first.length }
            }
        case ("NSError","description"), ("NSError","localizedDescription"):
            cpu.x[0] = try property(guestErrorDescription(object,localized:selector == "localizedDescription"))
        case ("NSError","code"):
            guard let code = attributes[object]?["code"] else { return false }
            cpu.x[0] = code
        case ("NSFileManager","containerURLForSecurityApplicationGroupIdentifier:"):
            // No guest shares the host's app-group entitlements or filesystem.
            cpu.x[0] = 0
        case ("NSError","errorWithDomain:code:userInfo:"), ("NSError","initWithDomain:code:userInfo:"):
            let error = try selector.hasPrefix("init") ? object : make(kind)
            attributes[error] = ["domain":arg,"code":second,"userInfo":cpu.x[4]]
            cpu.x[0] = error
        case ("NSError","domain"), ("NSError","userInfo"): cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("NSError","copy"), ("NSError","copyWithZone:"): cpu.x[0] = object
        case ("NSFileManager","defaultManager"):
            if collection.manager == 0 { collection.manager = try make(kind) }
            cpu.x[0] = collection.manager
        case ("NSFileManager","URLsForDirectory:inDomains:"), ("NSFileManager","URLForDirectory:inDomain:appropriateForURL:create:error:"):
            guard second == 1, let path = guestDirectory(arg) else {
                throw Stop("未対応の検索ディレクトリ")
            }
            let url = try fileURL(path)
            if selector.hasPrefix("URLs") {
                let array = try make("NSArray")
                collection.arrays[array] = [url]
                cpu.x[0] = array
            } else { cpu.x[0] = url }
        case ("NSFileManager","createDirectoryAtURL:withIntermediateDirectories:attributes:error:"),
             ("NSFileManager","createDirectoryAtPath:withIntermediateDirectories:attributes:error:"):
            let path = try selector.hasPrefix("createDirectoryAtURL") ? collection.filePaths[arg] : text(arg)
            guard let path, path.hasPrefix("/App/"), path.utf8.count <= 4096,
                  !path.split(separator:"/").contains("..") else { cpu.x[0] = 0; return true }
            let parts = path.split(separator:"/")
            guard parts.count <= 64, collection.directories.count + parts.count <= 4096 else { throw Stop("ディレクトリ上限") }
            let options = cpu.x[4]
            if type(options) == "NSConstantDictionary" { _ = try foundation("count",options,"NSConstantDictionary",0) }
            let modeKey = collection.dictionaries[options]?["sNSFilePosixPermissions"]
            var mode:Int?
            if let modeKey {
                guard let value = try numberValue(modeKey), (0...0o7777).contains(value) else {
                    try reportCocoaError(cpu.x[5],code:512)
                    return true
                }
                mode = value
            }
            var parent = ""
            for part in parts {
                let candidate = parent + "/" + part
                guard collection.files[candidate] == nil,
                      second != 0 || candidate == path || collection.directories.contains(candidate) else {
                    cpu.x[0] = 0
                    return true
                }
                if collection.directories.insert(candidate).inserted, let mode { collection.directoryModes[candidate] = mode }
                parent = candidate
            }
            cpu.x[0] = 1
        case ("NSFileManager","contentsOfDirectoryAtPath:error:"),
             ("NSFileManager","contentsOfDirectoryAtURL:includingPropertiesForKeys:options:error:"),
             ("NSFileManager","enumeratorAtURL:includingPropertiesForKeys:options:errorHandler:"):
            // Resource keys are prefetch hints. For the enumerator x5 is a
            // block, never an NSError**. An unavailable root returns nil.
            let enumerating = selector.hasPrefix("enumeratorAtURL")
            let names = selector == "contentsOfDirectoryAtPath:error:"
            let options = names ? 0 : cpu.x[4], error = names ? second : (enumerating ? 0 : cpu.x[5])
            let source:String? = try names ? text(arg) : collection.filePaths[arg]
            guard let raw = source, raw.hasPrefix("/"), raw.utf8.count <= 4096 else {
                try reportCocoaError(error,code:257)
                return true
            }
            let parts = raw.split(separator:"/")
            guard parts.first == "App", !parts.contains(".."), !raw.utf8.contains(0) else {
                try reportCocoaError(error,code:257)
                return true
            }
            let path = "/" + parts.filter { $0 != "." }.joined(separator:"/")
            guard collection.directories.contains(path) else {
                try reportCocoaError(error,code:260)
                return true
            }
            // Guest-created directories are ordinary directories. The guest
            // filesystem has no package metadata or symbolic links.
            guard !enumerating || options & ~7 == 0 else { throw Stop("未対応のディレクトリ列挙オプション") }
            let children = try guestDirectoryEntries(path,recursive:enumerating && options & 1 == 0,
                                                      hideDotFiles:options & 4 != 0)
            if names {
                cpu.x[0] = try property(children.map { String($0.dropFirst(path.count+1)) })
                return true
            }
            try charge(children.count)
            let array = try make(enumerating ? "NSDirectoryEnumerator" : "NSArray")
            collection.arrays[array] = try children.map(fileURL)
            if enumerating { attributes[array] = ["rootDepth":path.split(separator:"/").count] }
            cpu.x[0] = array
        case ("NSFileManager","attributesOfFileSystemForPath:error:"):
            let raw = try text(arg)
            guard raw.hasPrefix("/"), raw.utf8.count <= 4096, !raw.contains("\0") else {
                try reportCocoaError(second,code:258)
                return true
            }
            let parts = raw.split(separator:"/")
            guard parts.first == "App", !parts.contains("..") else {
                try reportCocoaError(second,code:257)
                return true
            }
            let path = "/" + parts.filter { $0 != "." }.joined(separator:"/")
            guard collection.directories.contains(path) || collection.files[path] != nil || sql.contains(path) else {
                try reportCocoaError(second,code:260)
                return true
            }
            cpu.x[0] = try property([
                "NSFileSystemSize":Collections.fileCapacity,
                "NSFileSystemFreeSize":collection.freeFileBytes,
                "NSFileSystemNodes":Collections.fileCountLimit + 4096,
                "NSFileSystemFreeNodes":max(0,Collections.fileCountLimit - collection.files.count) +
                                        max(0,4096 - collection.directories.count),
                "NSFileSystemNumber":1
            ])
        case ("NSFileManager","attributesOfItemAtPath:error:"):
            let raw = try text(arg), parts = raw.split(separator:"/")
            guard raw.hasPrefix("/"), raw.utf8.count <= 4096, !raw.utf8.contains(0),
                  parts.first == "App", !parts.contains("..") else {
                try reportCocoaError(second,code:257)
                return true
            }
            let path = "/" + parts.filter { $0 != "." }.joined(separator:"/")
            let directory = collection.directories.contains(path)
            guard directory || collection.files[path] != nil else {
                try reportCocoaError(second,code:260)
                return true
            }
            let mode = directory ? (collection.directoryModes[path] ?? 0o555) : 0o444
            let fields:[String:Any] = [
                "NSFileType":directory ? "NSFileTypeDirectory" : "NSFileTypeRegular",
                "NSFileSize":collection.files[path]?.count ?? 0, "NSFilePosixPermissions":mode
            ]
            cpu.x[0] = try property(fields)
        case ("NSFileManager","temporaryDirectory"): cpu.x[0] = try fileURL("/App/tmp")
        case ("NSFileManager","fileExistsAtPath:"), ("NSFileManager","fileExistsAtPath:isDirectory:"):
            let path = try text(arg)
            let found = collection.directories.contains(path)
            if selector.hasSuffix("isDirectory:"), second != 0 { try cpu.write(second,found ? 1 : 0,1) }
            cpu.x[0] = found || collection.files[path] != nil || sql.contains(path) ? 1 : 0
        case ("ATTrackingManager","trackingAuthorizationStatus"):
            // Guest tracking is restricted. Never request host permission.
            cpu.x[0] = 1
        case ("ATTrackingManager","requestTrackingAuthorizationWithCompletionHandler:"):
            if arg != 0 { try enqueueCallback(arg,argument:1) }
        case ("ASIdentifierManager","sharedManager"):
            if collection.adManager == 0 { collection.adManager = try make(kind) }
            cpu.x[0] = collection.adManager
        case ("ASIdentifierManager","isAdvertisingTrackingEnabled"): cpu.x[0] = 0
        case ("ASIdentifierManager","advertisingIdentifier"):
            if collection.zeroAdID == 0 {
                collection.zeroAdID = try make("NSUUID")
                collection.uuids[collection.zeroAdID] = UUID(uuidString:"00000000-0000-0000-0000-000000000000")
            }
            cpu.x[0] = collection.zeroAdID
        case ("UIApplication","canOpenURL:"):
            // No URL handlers are registered in the guest environment.
            cpu.x[0] = 0
        case ("NSURL","URLWithString:"), ("NSURL","initWithString:"),
             ("NSURL","URLWithString:relativeToURL:"), ("NSURL","initWithString:relativeToURL:"):
            let string = try text(arg)
            let base = selector.hasSuffix("relativeToURL:") ? collection.urls[second] : nil
            guard string.utf8.count <= 8192, let url = URL(string:string,relativeTo:base),
                  url.absoluteString.utf8.count <= 8192 else { cpu.x[0] = 0; return true }
            if url.isFileURL {
                guard url.host?.isEmpty != false else { throw Stop("外部ファイル URL は未対応です") }
                cpu.x[0] = try fileURL(url.path)
            } else {
                let ref = try selector.hasPrefix("init") ? object : make("NSURL")
                collection.urls[ref] = url.absoluteURL
                cpu.x[0] = ref
            }
        case ("NSURL","isEqual:"):
            cpu.x[0] = objects[arg] == "NSURL" && urlKey(object) == urlKey(arg) ? 1 : 0
        case ("NSURL","hash"): cpu.x[0] = urlKey(object).hashValue
        case ("NSURL","copy"), ("NSURL","copyWithZone:"), ("NSURL","absoluteURL"): cpu.x[0] = object
        case ("NSURL","absoluteString"), ("NSURL","description"), ("NSURL","scheme"), ("NSURL","host"), ("NSURL","query"),
             ("NSURL","fragment"), ("NSURL","port"):
            var url = collection.urls[object]
            if let path = collection.filePaths[object] {
                var components = URLComponents()
                components.scheme = "file"
                components.host = ""
                components.path = path
                url = components.url
            }
            switch selector {
            case "scheme": cpu.x[0] = try property(url?.scheme)
            case "host": cpu.x[0] = try property(url?.host)
            case "query": cpu.x[0] = try property(url?.query)
            case "fragment": cpu.x[0] = try property(url?.fragment)
            case "port": cpu.x[0] = try property(url?.port)
            default: cpu.x[0] = try property(url?.absoluteString)
            }
        case ("NSURL","fileURLWithPathComponents:"), ("NSString","pathWithComponents:"):
            let parts = try elements(arg)
            guard !parts.isEmpty, parts.count <= 256 else { throw Stop("パス要素数が不正です") }
            var path = ""
            for id in parts {
                guard ["NSString","NSMutableString"].contains(type(id)) else { throw Stop("文字列以外のパス要素") }
                let part = try text(id)
                guard !part.utf8.contains(0), path.utf8.count + part.utf8.count <= 4096 else {
                    throw Stop("パスの長さまたは文字が不正です")
                }
                if path.isEmpty && part.hasPrefix("/") { path = "/" }
                for segment in part.split(separator:"/") {
                    if !path.isEmpty && !path.hasSuffix("/") { path.append("/") }
                    path += segment
                }
            }
            guard path.utf8.count <= 4096 else { throw Stop("パスの長さ上限") }
            cpu.x[0] = try kind == "NSURL" ? fileURL(path) : property(path)
        case ("NSURL","fileURLWithPath:"), ("NSURL","fileURLWithPath:isDirectory:"):
            cpu.x[0] = try fileURL(text(arg))
        case ("NSURL","resourceValuesForKeys:error:"), ("NSURL","setResourceValue:forKey:error:"),
             ("NSURL","getResourceValue:forKey:error:"):
            let setting = selector == "setResourceValue:forKey:error:"
            let multiple = selector == "resourceValuesForKeys:error:"
            let error = multiple ? second : cpu.x[4]
            guard let path = collection.filePaths[object], path.hasPrefix("/"),
                  path.utf8.count <= 4096, !path.utf8.contains(0) else {
                try reportCocoaError(error,code:257)
                return true
            }
            let parts = path.split(separator:"/")
            guard parts.first == "App", !parts.contains("..") else {
                try reportCocoaError(error,code:257)
                return true
            }
            let normalized = "/" + parts.filter { $0 != "." }.joined(separator:"/")
            let directory = collection.directories.contains(normalized)
            let file = collection.files[normalized]
            guard directory || file != nil || sql.contains(normalized) else {
                try reportCocoaError(error,code:260)
                return true
            }
            if setting {
                guard try text(second) == "NSURLIsExcludedFromBackupKey",
                      let flag = try numberValue(arg), flag == 0 || flag == 1 else {
                    try reportCocoaError(error,code:3328)
                    return true
                }
                // Session-local metadata only. Never modify a host URL.
                if flag == 1 { collection.excludedFromBackup.insert(normalized) }
                else { collection.excludedFromBackup.remove(normalized) }
                cpu.x[0] = 1
                return true
            }
            let name = normalized.split(separator:"/").last.map(String.init) ?? ""
            var values = [String:Any]()
            let keys = try multiple ? elements(arg) : [second]
            guard keys.count <= 256 else { throw Stop("URL 属性の取得上限") }
            for ref in keys {
                let key = try text(ref)
                switch key {
                case "NSURLNameKey": values[key] = name
                case "NSURLIsDirectoryKey": values[key] = directory
                case "NSURLIsRegularFileKey": values[key] = !directory
                case "NSURLIsSymbolicLinkKey": values[key] = false
                case "NSURLIsExcludedFromBackupKey": values[key] = collection.excludedFromBackup.contains(normalized)
                case "NSURLIsHiddenKey": values[key] = name.hasPrefix(".")
                case "NSURLFileResourceTypeKey":
                    values[key] = directory ? "NSURLFileResourceTypeDirectory" : "NSURLFileResourceTypeRegular"
                case "NSURLFileSizeKey","NSURLTotalFileSizeKey":
                    if let file { values[key] = file.count }
                case "NSURLVolumeAvailableCapacityKey": values[key] = collection.freeFileBytes
                case "NSURLVolumeTotalCapacityKey": values[key] = Collections.fileCapacity
                default: break // No dates or other host filesystem attributes.
                }
            }
            if multiple { cpu.x[0] = try property(values) }
            else {
                if arg != 0 { try cpu.write(arg,property(values[text(second)]),8) }
                cpu.x[0] = 1
            }
        case ("NSURL","checkResourceIsReachableAndReturnError:"):
            guard let path = collection.filePaths[object] else { throw Stop("ゲストのファイル URL がありません") }
            if collection.files[path] != nil || collection.directories.contains(path) || sql.contains(path) {
                cpu.x[0] = 1
            } else { try reportCocoaError(arg,code:260) }
        case ("NSURL","isFileURL"): cpu.x[0] = collection.filePaths[object] == nil ? 0 : 1
        case ("NSURL","lastPathComponent"), ("NSURL","pathExtension"), ("NSURL","pathComponents"):
            if let path = collection.filePaths[object] {
                let value = path as NSString
                switch selector {
                case "lastPathComponent": cpu.x[0] = try property(value.lastPathComponent)
                case "pathExtension": cpu.x[0] = try property(value.pathExtension)
                default: cpu.x[0] = try property(value.pathComponents)
                }
            } else if let url = collection.urls[object] {
                switch selector {
                case "lastPathComponent": cpu.x[0] = try property(url.lastPathComponent)
                case "pathExtension": cpu.x[0] = try property(url.pathExtension)
                default: cpu.x[0] = try property(url.pathComponents)
                }
            } else { cpu.x[0] = 0 }
        case ("NSURL","URLByDeletingPathExtension"), ("NSURL","URLByDeletingLastPathComponent"):
            let suffix = selector == "URLByDeletingPathExtension"
            if let path = collection.filePaths[object] {
                let value = path as NSString
                cpu.x[0] = try fileURL(suffix ? value.deletingPathExtension : value.deletingLastPathComponent)
            } else if let url = collection.urls[object] {
                let ref = try make("NSURL")
                collection.urls[ref] = suffix ? url.deletingPathExtension() : url.deletingLastPathComponent()
                cpu.x[0] = ref
            } else { cpu.x[0] = 0 }
        case ("NSURL","path"):
            cpu.x[0] = try property(collection.filePaths[object] ?? collection.urls[object]?.path)
        case ("NSURL","URLByAppendingPathExtension:"):
            guard let path = collection.filePaths[object] else { throw Stop("ゲストのファイル URL がありません") }
            let suffix = try text(arg)
            guard !suffix.contains("/"), !suffix.contains("\\"), !suffix.utf8.contains(0),
                  let result = (path as NSString).appendingPathExtension(suffix) else {
                cpu.x[0] = 0
                return true
            }
            cpu.x[0] = try fileURL(result)
        case ("NSURL","URLByAppendingPathComponent:"), ("NSURL","URLByAppendingPathComponent:isDirectory:"):
            guard let base = collection.filePaths[object] else { throw Stop("ゲストのファイル URL がありません") }
            cpu.x[0] = try fileURL(base + "/" + text(arg))
        case ("NSString","stringByAppendingPathComponent:"):
            cpu.x[0] = try property((text(object) as NSString).appendingPathComponent(text(arg)))
        case ("NSPointerArray","weakObjectsPointerArray"):
            let array = try make(kind)
            collection.weakPointerArrays[array] = []
            cpu.x[0] = array
        case ("NSPointerArray",_):
            // IDs are never reused in a guest session. Check liveness on read
            // without retaining a reference or collapsing nil slots.
            guard var slots = collection.weakPointerArrays[object] else { return false }
            func live(_ id:Int) -> Bool {
                id != 0 && ui.nativeCounts[id] != 0 && (type(id) != "?" || isStableBlock(id))
            }
            func checked(_ id:Int) throws -> Int {
                guard id == 0 || live(id) else { throw Stop("無効なゲスト弱参照") }
                return id
            }
            switch selector {
            case "copy","copyWithZone:":
                try charge(slots.count)
                let copy = try make(kind)
                collection.weakPointerArrays[copy] = slots
                cpu.x[0] = copy
                return true
            case "countByEnumeratingWithState:objects:count:":
                // NSFastEnumeration includes nil slots, unlike allObjects.
                let start = try cpu.read(arg,8)
                guard (0...slots.count).contains(start), cpu.x[4] >= 0 else { throw Stop("不正な列挙状態") }
                let count = min(cpu.x[4],slots.count-start)
                for i in 0..<count {
                    let value = slots[start+i]
                    try cpu.write(second &+ 8*i,live(value) ? value : 0,8)
                }
                try cpu.write(arg,start+count,8)
                try cpu.write(arg &+ 8,second,8)
                try cpu.write(arg &+ 16,object &+ 128,8)
                cpu.x[0] = count
                return true
            case "count": cpu.x[0] = slots.count
            case "setCount:":
                guard (0...4096).contains(arg) else { throw Stop("弱参照配列の容量超過") }
                if arg < slots.count { slots.removeLast(slots.count-arg) }
                else {
                    try charge(arg-slots.count)
                    slots += Array(repeating:0,count:arg-slots.count)
                }
            case "addPointer:", "insertPointer:atIndex:":
                let index = selector == "addPointer:" ? slots.count : second
                guard (0...slots.count).contains(index), slots.count < 4096 else { throw Stop("弱参照の追加位置が不正です") }
                let pointer = try checked(arg)
                try charge(1)
                slots.insert(pointer,at:index)
            case "pointerAtIndex:", "removePointerAtIndex:", "replacePointerAtIndex:withPointer:":
                guard slots.indices.contains(arg) else { throw Stop("弱参照の添字が範囲外です") }
                if selector == "pointerAtIndex:" { cpu.x[0] = live(slots[arg]) ? slots[arg] : 0 }
                else if selector == "removePointerAtIndex:" { slots.remove(at:arg) }
                else { slots[arg] = try checked(second) }
            case "compact": slots.removeAll { !live($0) }
            case "allObjects":
                let values = slots.filter(live)
                try charge(values.count)
                let list = try make("NSArray")
                collection.arrays[list] = values
                cpu.x[0] = list
            default: return false
            }
            if selector != "count" && selector != "pointerAtIndex:" && selector != "allObjects" {
                try cpu.write(object &+ 128,cpu.read(object &+ 128,8) &+ 1,8)
                collection.weakPointerArrays[object] = slots
            }
        case ("NSMapTable","strongToStrongObjectsMapTable"), ("NSMapTable","weakToWeakObjectsMapTable"),
             ("NSMapTable","mapTableWithKeyOptions:valueOptions:"),
             ("NSMapTable","weakToStrongObjectsMapTable"), ("NSMapTable","strongToWeakObjectsMapTable"):
            let ref = try make(kind)
            if selector == "mapTableWithKeyOptions:valueOptions:" { attributes[ref] = ["keys":arg,"values":second] }
            cpu.x[0] = ref
        case ("NSMapTable","initWithKeyOptions:valueOptions:capacity:"):
            // Capacity is a hint. Entries are charged on insertion, as for
            // the class constructor, without preallocating guest-sized buffers.
            guard (0...4096).contains(cpu.x[4]) else { throw Stop("NSMapTable の容量上限") }
            attributes[object] = ["keys":arg,"values":second]
            collection.dictionaries[object] = [:]
            cpu.x[0] = object
        case ("NSMapTable","setObject:forKey:"):
            let k = try mapKey(second)
            if collection.dictionaries[object]?[k] == nil { try charge(1) }
            collection.dictionaries[object,default:[:]][k] = arg
        case ("NSMapTable","objectForKey:"):
            let k = try mapKey(arg)
            cpu.x[0] = collection.dictionaries[object]?[k] ?? 0
        case ("NSMapTable","removeObjectForKey:"):
            let k = try mapKey(arg)
            collection.dictionaries[object]?.removeValue(forKey:k)
        case ("NSMapTable","removeAllObjects"): collection.dictionaries[object] = [:]
        case ("NSMapTable","dictionaryRepresentation"):
            let dict = try make("NSDictionary")
            for (raw,item) in collection.dictionaries[object] ?? [:] {
                guard let pointer = Int(raw) else { throw Stop("NSMapTable のキー不正") }
                let k = try key(pointer)
                originalKeys[dict,default:[:]][k] = pointer
                collection.dictionaries[dict,default:[:]][k] = item
            }
            cpu.x[0] = dict
        case ("NSMapTable","keyEnumerator"), ("NSMapTable","objectEnumerator"):
            let dict = collection.dictionaries[object] ?? [:]
            try charge(dict.count)
            let iterator = try make("NSEnumerator")
            collection.arrays[iterator] = try dict.keys.sorted().map { raw in
                guard let value = dict[raw], let key = Int(raw) else { throw Stop("NSMapTable のキー不正") }
                return selector == "keyEnumerator" ? key : value
            }
            cpu.x[0] = iterator
        case ("NSArray","reverseObjectEnumerator"), ("NSMutableArray","reverseObjectEnumerator"),
             ("NSArray","objectEnumerator"), ("NSMutableArray","objectEnumerator"),
             ("NSSet","objectEnumerator"), ("NSMutableSet","objectEnumerator"):
            let items = try elements(object)
            try charge(items.count)
            let iterator = try make("NSEnumerator")
            collection.arrays[iterator] = selector == "reverseObjectEnumerator" ? Array(items.reversed()) : items
            cpu.x[0] = iterator
        case ("NSDirectoryEnumerator","level"), ("NSDirectoryEnumerator","skipDescendants"),
             ("NSDirectoryEnumerator","skipDescendents"):
            guard let depth = attributes[object]?["rootDepth"], let items = collection.arrays[object] else {
                throw Stop("ディレクトリ列挙状態がありません")
            }
            let current = attributes[object]?["current"] ?? 0
            guard let path = collection.filePaths[current] else { cpu.x[0] = 0; return true }
            if selector == "level" {
                cpu.x[0] = path.split(separator:"/").count-depth
            } else if collection.directories.contains(path) {
                var index = attributes[object]?["index"] ?? 0
                let prefix = path + "/"
                while index < items.count, collection.filePaths[items[index]]?.hasPrefix(prefix) == true { index += 1 }
                attributes[object]?["index"] = index
            }
        case ("NSEnumerator","nextObject"), ("NSEnumerator","allObjects"),
             ("NSDirectoryEnumerator","nextObject"), ("NSDirectoryEnumerator","allObjects"):
            let index = attributes[object]?["index"] ?? 0, values = collection.arrays[object] ?? []
            if selector == "nextObject" {
                cpu.x[0] = index < values.count ? values[index] : 0
                attributes[object,default:[:]]["index"] = min(index+1,values.count)
            } else {
                let list = try make("NSArray")
                collection.arrays[list] = Array(values.dropFirst(index))
                attributes[object,default:[:]]["index"] = values.count
                cpu.x[0] = list
            }
            if kind == "NSDirectoryEnumerator" { attributes[object]?["current"] = selector == "nextObject" ? cpu.x[0] : 0 }
        case ("NSMapTable","count"): cpu.x[0] = collection.dictionaries[object]?.count ?? 0
        case ("NSURLCache","initWithMemoryCapacity:diskCapacity:diskPath:"),
             ("NSURLCache","initWithMemoryCapacity:diskCapacity:directoryURL:"):
            // Keep configuration guest-local. The guest has no host URL session.
            attributes[object] = ["memoryCapacity":arg,"diskCapacity":second]
            cpu.x[0] = object
        case ("NSURLCache","sharedURLCache"):
            if collection.urlCache == 0 { collection.urlCache = try make(kind) }
            cpu.x[0] = collection.urlCache
        case ("NSURLCache","setSharedURLCache:"): collection.urlCache = arg
        case ("NSURLCache","memoryCapacity"), ("NSURLCache","diskCapacity"):
            cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("NSURLCache","setMemoryCapacity:"): attributes[object,default:[:]]["memoryCapacity"] = arg
        case ("NSURLCache","setDiskCapacity:"): attributes[object,default:[:]]["diskCapacity"] = arg
        case ("NSBundle","localizedStringForKey:value:table:"):
            let key = try text(arg), tableRef = cpu.x[4]
            let name = try tableRef == 0 ? "" : text(tableRef)
            guard !name.contains("/"), name.utf8.count <= 255 else { throw Stop("文字列テーブル名が不正です") }
            let bundle = collection.filePaths[object]?.split(separator:"/").last.map(String.init) ?? ""
            let table = bundle + "/" + (name.isEmpty ? "Localizable" : name) + ".strings"
            if collection.tables[table] == nil, let bytes = collection.bundles[table] {
                guard let dict = try? PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:String],
                      dict.count <= 16384 else { throw Stop("未対応の文字列テーブル") }
                guard collection.entries + dict.count <= cpu.objectLimit*8 else { throw Stop("文字列テーブルの上限") }
                collection.entries += dict.count
                collection.tables[table] = dict
            }
            if let value = collection.tables[table]?[key] { cpu.x[0] = try property(value) }
            else if second != 0, try !text(second).isEmpty { cpu.x[0] = second }
            else { cpu.x[0] = arg }
        case ("NSBundle","bundleWithPath:"), ("NSBundle","bundleWithURL:"):
            let path = try selector.hasSuffix("URL:") ? collection.filePaths[arg] : text(arg)
            guard let path, let app = info["CFBundleExecutable"] as? String, !app.contains("/"),
                  path.hasPrefix("/App/"+app+".app/") else { cpu.x[0] = 0; return true }
            let name = String(path.dropFirst(("/App/"+app+".app/").count))
            guard !name.contains("/"), let bytes = collection.bundles[name] else { cpu.x[0] = 0; return true }
            if let ref = collection.bundleIDs[path] { cpu.x[0] = ref; return true }
            guard let metadata = try? PropertyListSerialization.propertyList(from:bytes,format:nil) as? [String:Any] else {
                cpu.x[0] = 0
                return true
            }
            let ref = try make("NSBundle")
            collection.bundleIDs[path] = ref
            collection.bundleInfo[ref] = metadata
            collection.filePaths[ref] = path
            cpu.x[0] = ref
        case ("NSBundle","bundleForClass:"):
            let name = type(arg)
            let cls = ui.bridgedClasses[name] == arg ? (classIDs[name] ?? arg) : arg
            guard classes[cls] != nil else { throw Stop("NSBundle.bundleForClass: クラスの所属先を特定できません") }
            guard ui.specializations.contains(cls) || ((try? image.offset(cls)) ?? Int.max) < image.bytes.count else {
                throw Stop("外部 Framework のバンドルは未対応です")
            }
            if mainBundle == 0 { mainBundle = try make(kind) }
            cpu.x[0] = mainBundle
        case ("NSPersistentStoreCoordinator","initWithManagedObjectModel:"):
            guard collection.models[arg] != nil else { cpu.x[0] = 0; return true }
            attributes[object,default:[:]]["managedObjectModel"] = arg
            cpu.x[0] = object
        case ("NSPersistentStoreCoordinator","managedObjectModel"):
            cpu.x[0] = attributes[object]?["managedObjectModel"] ?? 0
        case ("NSManagedObjectModel","initWithContentsOfURL:"):
            guard let path = collection.filePaths[arg], let model = collection.modelFiles[path] else {
                cpu.x[0] = 0
                return true
            }
            collection.models[object] = model
            cpu.x[0] = object
        case ("NSManagedObjectModel","entityVersionHashesByName"):
            guard let model = collection.models[object] else { return false }
            cpu.x[0] = try property(model.hashes)
        case ("NSBundle","URLForResource:withExtension:"), ("NSBundle","pathForResource:ofType:"),
             ("NSBundle","URLForResource:withExtension:subdirectory:"), ("NSBundle","pathForResource:ofType:inDirectory:"):
            let nested = selector.hasSuffix("subdirectory:") || selector.hasSuffix("inDirectory:")
            let directory = try nested ? text(cpu.x[4]) : ""
            guard let path = try bundleResource(object,name:text(arg),ext:text(second),directory:directory) else {
                cpu.x[0] = 0
                return true
            }
            cpu.x[0] = try selector.hasPrefix("URL") ? fileURL(path) : property(path)
        case ("NSBundle","mainBundle"):
            if mainBundle == 0 { mainBundle = try make(kind) }
            cpu.x[0] = mainBundle
        case ("NSBundle","bundlePath"), ("NSBundle","resourcePath"), ("NSBundle","executablePath"),
             ("NSBundle","bundleURL"), ("NSBundle","resourceURL"), ("NSBundle","executableURL"):
            guard let executable = info["CFBundleExecutable"] as? String, !executable.contains("/") else { throw Stop("実行ファイル名がありません") }
            if collection.bundleInfo[object] != nil && selector.hasPrefix("executable") { cpu.x[0] = 0; return true }
            let path = collection.filePaths[object] ?? ("/App/" + executable + ".app" + (selector.hasPrefix("executable") ? "/" + executable : ""))
            cpu.x[0] = try selector.hasSuffix("URL") ? fileURL(path) : property(path)
        case ("NSString","lastPathComponent"), ("NSString","pathExtension"),
             ("NSString","stringByDeletingLastPathComponent"), ("NSString","stringByDeletingPathExtension"):
            let path = try text(object) as NSString
            let result:String
            switch selector {
            case "lastPathComponent": result = path.lastPathComponent
            case "pathExtension": result = path.pathExtension
            case "stringByDeletingLastPathComponent": result = path.deletingLastPathComponent
            default: result = path.deletingPathExtension
            }
            cpu.x[0] = try property(result)
        case ("NSBundle","preferredLocalizations"), ("NSBundle","localizations"),
             ("NSBundle","developmentLocalization"), ("NSBundle","preferredLocalizationsFromArray:"),
             ("NSBundle","preferredLocalizationsFromArray:forPreferences:"):
            let info = collection.bundleInfo[object] ?? self.info
            let region = info["CFBundleDevelopmentRegion"] as? String
            if selector == "developmentLocalization" {
                cpu.x[0] = try property(region)
                return true
            }
            var languages = (info["CFBundleLocalizations"] as? [String]) ?? []
            if selector.hasPrefix("preferredLocalizationsFromArray") {
                languages = try elements(arg).map { try text($0) }
            } else if let region, !languages.contains(region) { languages.append(region) }
            guard languages.count <= 512 else { throw Stop("対応言語の上限") }
            if selector != "localizations", !languages.isEmpty {
                let preferences = try selector.hasSuffix("forPreferences:") && second != 0
                    ? elements(second).map { try text($0) } : Locale.preferredLanguages
                #if canImport(Darwin)
                languages = Bundle.preferredLocalizations(from:languages,forPreferences:preferences)
                #else
                let tags = languages.map { $0.replacingOccurrences(of:"_",with:"-").lowercased() }
                var choice = languages[0]
                for preferred in preferences.prefix(64) {
                    let tag = preferred.replacingOccurrences(of:"_",with:"-").lowercased()
                    if let i = tags.firstIndex(of:tag) ?? tags.firstIndex(of:String(tag.prefix { $0 != "-" })) {
                        choice = languages[i]
                        break
                    }
                }
                languages = [choice]
                #endif
            }
            cpu.x[0] = try property(languages)
        case ("NSBundle","bundleIdentifier"): cpu.x[0] = try property((collection.bundleInfo[object] ?? info)["CFBundleIdentifier"])
        case ("NSBundle","objectForInfoDictionaryKey:"):
            let name = try text(arg)
            if let metadata = collection.bundleInfo[object] { cpu.x[0] = try property(metadata[name]) }
            else { cpu.x[0] = try property(localized?[name] ?? info[name]) }
        case ("NSBundle","localizedInfoDictionary"):
            if collection.bundleInfo[object] != nil { cpu.x[0] = 0; return true }
            if localizedInfo == 0 { localizedInfo = try property(localized) }
            cpu.x[0] = localizedInfo
        case ("NSBundle","infoDictionary"):
            if let metadata = collection.bundleInfo[object] { cpu.x[0] = try property(metadata); return true }
            if infoDictionary == 0 { infoDictionary = try property(info) }
            cpu.x[0] = infoDictionary
        case ("NSMutableString","stringWithString:"), ("NSMutableString","initWithString:"),
             ("NSString","stringWithString:"), ("NSString","initWithString:"):
            let value = try text(arg)
            let target = try selector.hasPrefix("init") ? object : make(kind)
            stringValues[target] = value
            cpu.x[0] = target
        case ("NSMutableString","replaceOccurrencesOfString:withString:options:range:"):
            let value = try text(object) as NSString
            let pattern = try text(arg), replacement = try text(second)
            let flags = cpu.x[4], start = cpu.x[5], length = cpu.x[6]
            guard start >= 0, length >= 0, start <= value.length-length, flags & ~3 == 0 else {
                throw Stop("置換の範囲またはオプションが未対応です")
            }
            guard !pattern.isEmpty else { cpu.x[0] = 0; return true }
            let options = NSString.CompareOptions(rawValue:UInt(flags))
            var index = start, count = 0
            var result = value.substring(to:start)
            let limit = min(65536,cpu.remainingTransfer)
            while index < start+length {
                let range = value.range(of:pattern,options:options,range:NSRange(location:index,length:start+length-index))
                if range.location == NSNotFound { break }
                guard range.length > 0 else { throw Stop("置換の長さが不正です") }
                result += value.substring(with:NSRange(location:index,length:range.location-index))
                guard result.utf8.count + replacement.utf8.count <= limit else { throw Stop("文字列上限") }
                result += replacement
                index = range.location+range.length
                count += 1
            }
            result += value.substring(from:index)
            guard result.utf8.count <= limit else { throw Stop("文字列上限") }
            cpu.remainingTransfer -= result.utf8.count
            stringValues[object] = result
            cpu.x[0] = count
        case ("NSMutableString","stringWithCapacity:"), ("NSMutableString","initWithCapacity:"),
             ("NSMutableString","string"), ("NSString","string"):
            let value = try selector.hasPrefix("init") ? object : make(kind)
            stringValues[value] = ""
            cpu.x[0] = value
        case ("NSMutableString","appendString:"), ("NSMutableString","setString:"):
            let prefix = selector == "setString:" ? "" : (stringValues[object] ?? "")
            let suffix = try text(arg)
            guard prefix.utf8.count + suffix.utf8.count <= 65536 else { throw Stop("文字列上限") }
            stringValues[object] = prefix + suffix
            cpu.x[0] = object
        case ("NSMutableString","description"), ("NSMutableString","copy"), ("NSMutableString","copyWithZone:"),
             ("NSString","mutableCopy"), ("NSMutableString","mutableCopy"):
            let value = try make(selector == "mutableCopy" ? "NSMutableString" : "NSString")
            stringValues[value] = try text(object)
            cpu.x[0] = value
        case ("NSNull","null"):
            if ui.nullObject == 0 { ui.nullObject = try make("NSNull") }
            cpu.x[0] = ui.nullObject
        case ("NSNull","copy"), ("NSNull","copyWithZone:"), ("NSString","copyWithZone:"), ("NSString","copy"), ("NSNumber","copyWithZone:"), ("NSNumber","copy"),
             ("NSArray","copyWithZone:"), ("NSArray","copy"), ("NSDictionary","copyWithZone:"), ("NSDictionary","copy"):
            cpu.x[0] = object
        case ("NSString","initWithData:encoding:"):
            guard [1,4,5,10,0x94000100,0x90000100].contains(second) else { throw Stop("未対応の文字コード") }
            guard var data = collection.data[arg], data.count <= min(65536,cpu.remainingTransfer) else {
                throw Stop("文字列のデータ上限または無効なデータ")
            }
            cpu.remainingTransfer -= data.count
            if let address = attributes[arg]?["bytes"] {
                for i in data.indices { data[i] = UInt8(try cpu.read(address &+ i,1)) }
            }
            guard let value = String(data:data,encoding:String.Encoding(rawValue:UInt(second))) else {
                cpu.x[0] = 0
                return true
            }
            stringValues[object] = value
            cpu.x[0] = object
        case ("NSString","initWithBytesNoCopy:length:encoding:freeWhenDone:"),
             ("NSString","initWithBytes:length:encoding:"):
            guard (0...65536).contains(second) else { throw Stop("NSString の長さ上限") }
            let encoding:String.Encoding
            switch cpu.x[4] {
            case 1: encoding = .ascii
            case 4: encoding = .utf8
            case 10,0x94000100: encoding = .utf16LittleEndian
            case 0x90000100: encoding = .utf16BigEndian
            default: throw Stop("未対応の NSString エンコーディング")
            }
            let bytes = try (0..<second).map { UInt8(try cpu.read(arg &+ $0,1)) }
            guard let value = String(bytes:bytes,encoding:encoding) else { cpu.x[0] = 0; return true }
            stringValues[object] = value
            cpu.x[0] = object
        case ("NSString","initWithCString:encoding:"), ("NSString","stringWithCString:encoding:"), ("NSString","stringWithUTF8String:"), ("NSString","initWithUTF8String:"):
            var data = [UInt8]()
            for i in 0...8192 {
                let byte = try cpu.read(arg &+ i,1)
                if byte == 0 { break }
                guard i < 8192 else { throw Stop("UTF-8 文字列上限") }
                data.append(UInt8(byte))
            }
            let encoding = selector.hasSuffix("CString:encoding:") ? second : 4
            guard encoding == 1 || encoding == 4 else { throw Stop("文字コードが未対応です") }
            guard let value = String(bytes:data,encoding:encoding == 1 ? .ascii : .utf8) else { cpu.x[0] = 0; return true }
            let id = try selector.hasPrefix("initWith") ? object : make(kind)
            stringValues[id] = value
            cpu.x[0] = id
        case ("NSString","cStringUsingEncoding:"), ("NSMutableString","cStringUsingEncoding:"),
             ("NSString","lengthOfBytesUsingEncoding:"), ("NSString","dataUsingEncoding:"),
             ("NSString","dataUsingEncoding:allowLossyConversion:"), ("NSString","getCString:maxLength:encoding:"):
            let cString = selector.hasPrefix("getCString:")
            let code = cString ? cpu.x[4] : arg
            guard [1,4,5,10,0x94000100,0x90000100].contains(code) else { throw Stop("未対応の文字コード") }
            let encoding = String.Encoding(rawValue:UInt(code))
            let lossy = selector.hasSuffix("allowLossyConversion:") && second != 0
            guard let bytes = try text(object).data(using:encoding,allowLossyConversion:lossy) else {
                cpu.x[0] = 0
                return true
            }
            if selector == "lengthOfBytesUsingEncoding:" { cpu.x[0] = bytes.count }
            else if selector == "cStringUsingEncoding:" {
                let terminator = [10,0x94000100,0x90000100].contains(code) ? 2 : 1
                guard bytes.count <= cpu.remainingTransfer - terminator else { throw Stop("文字列の転送上限") }
                let address = try cpu.reserve(bytes.count + terminator)
                cpu.remainingTransfer -= bytes.count + terminator
                for (i,b) in bytes.enumerated() { try cpu.write(address+i,Int(b),1) }
                try cpu.write(address+bytes.count,0,terminator)
                cpu.x[0] = address
            } else if cString {
                guard second > bytes.count, bytes.count <= cpu.remainingTransfer else { cpu.x[0] = 0; return true }
                cpu.remainingTransfer -= bytes.count
                for (i,b) in bytes.enumerated() { try cpu.write(arg &+ i,Int(b),1) }
                try cpu.write(arg &+ bytes.count,0,1)
                cpu.x[0] = 1
            } else {
                guard bytes.count <= cpu.remainingTransfer else { throw Stop("データ容量上限") }
                cpu.remainingTransfer -= bytes.count
                let result = try make("NSData")
                collection.data[result] = bytes
                cpu.x[0] = result
            }
        case ("NSString","UTF8String"), ("NSString","fileSystemRepresentation"), ("NSURL","fileSystemRepresentation"):
            let bytes:[UInt8]
            if kind == "NSURL" {
                guard let path = collection.filePaths[object] else { cpu.x[0] = 0; return true }
                bytes = Array(path.utf8)
            } else { bytes = Array(try text(object).utf8) }
            if selector == "fileSystemRepresentation", bytes.contains(0) || bytes.count >= 1024 {
                cpu.x[0] = 0
                return true
            }
            let address = try cpu.reserve(bytes.count+1)
            for (i,b) in bytes.enumerated() { try cpu.write(address+i,Int(b),1) }
            try cpu.write(address+bytes.count,0,1)
            cpu.x[0] = address
        case ("NSMutableString","appendFormat:"),
             ("NSString","initWithFormat:arguments:"), ("NSString","stringWithFormat:"), ("NSString","initWithFormat:"),
             ("NSMutableString","initWithFormat:arguments:"), ("NSMutableString","stringWithFormat:"), ("NSMutableString","initWithFormat:"):
            let format = try text(arg)
            // On Darwin ARM64 only the explicit va_list comes from x3.
            var slot = selector.hasSuffix("arguments:") ? second : cpu.x[31]
            var value = "", chars = format.makeIterator()
            while let ch = chars.next() {
                if ch != "%" { value.append(ch); continue }
                var code = chars.next()
                if code == "%" { value.append("%"); continue }
                let pad = code == "0" ? "0" : " "
                var width = 0
                while let digit = code?.wholeNumberValue {
                    width = width*10 + digit
                    guard width <= 512 else { throw Stop("書式幅の上限") }
                    code = chars.next()
                }
                var precision:Int?
                if code == "." {
                    code = chars.next()
                    var digits = 0
                    while let n = code?.wholeNumberValue {
                        digits = 10*digits+n
                        guard digits <= 512 else { throw Stop("書式精度の上限") }
                        code = chars.next()
                    }
                    precision = digits
                }
                var wide = false
                while code == "l" || code == "z" { wide = true; code = chars.next() }
                let raw = try cpu.read(slot,8)
                slot &+= 8
                let u = UInt(bitPattern:raw) & (wide ? UInt.max : 0xffffffff)
                switch code {
                case "s":
                    var bytes = [UInt8]()
                    let maximum = precision ?? 8192
                    if raw != 0 {
                        for i in 0...maximum {
                            if precision != nil && i == maximum { break }
                            let byte = try cpu.read(raw &+ i,1)
                            if byte == 0 { break }
                            guard i < maximum else { throw Stop("書式文字列の上限") }
                            bytes.append(UInt8(byte))
                        }
                    }
                    let string = raw == 0 ? "(null)" : String(decoding:bytes,as:UTF8.self)
                    value += String(repeating:" ",count:max(0,width-string.utf8.count)) + string
                case "c": value.unicodeScalars.append(UnicodeScalar(UInt8(truncatingIfNeeded:raw)))
                case "C": value += String(decoding:[UInt16(truncatingIfNeeded:raw)],as:UTF16.self)
                case "p": value += "0x" + String(UInt(bitPattern:raw),radix:16)
                case "f","g","e":
                    let number = Double(bitPattern:UInt64(truncatingIfNeeded:raw))
                    let specifier = code == "f" ? "%.*f" : (code == "g" ? "%.*g" : "%.*e")
                    let string = String(format:specifier,Int32(precision ?? 6),number)
                    value += String(repeating:pad,count:max(0,width-string.count)) + string
                case "d","i","u","x","X":
                    var number:String
                    if code == "u" { number = String(u) }
                    else if code == "x" || code == "X" { number = String(u,radix:16,uppercase:code == "X") }
                    else { number = wide ? String(raw) : String(Int32(truncatingIfNeeded:raw)) }
                    if let precision {
                        let negative = number.hasPrefix("-")
                        let digits = negative ? String(number.dropFirst()) : number
                        number = (negative ? "-" : "") + String(repeating:"0",count:max(0,precision-digits.count)) + digits
                        if precision == 0 && digits == "0" { number = "" }
                    }
                    let padding = String(repeating:precision == nil ? pad : " ",count:max(0,width-number.count))
                    if pad == "0", number.hasPrefix("-") { value += "-" + padding + number.dropFirst() }
                    else { value += padding + number }
                case "@":
                    if raw == 0 { value += "(null)" }
                    else if classReference(raw) { value += type(raw) }
                    else if type(raw) == "NSString" || type(raw) == "NSMutableString" { value += try text(raw) }
                    else if let number = try numberValue(raw) { value += String(number) }
                    else if type(raw) == "NSError" { value += try guestErrorDescription(raw) }
                    else { value += try formattedDescription(raw) }
                default: throw Stop("未対応の NSString 書式")
                }
                guard value.utf8.count <= 65536 else { throw Stop("文字列上限") }
            }
            if selector == "appendFormat:" {
                // Appending a formatted fragment does not return a temporary
                // NSString. Only mutate the receiver after validating the format.
                guard (stringValues[object]?.utf8.count ?? 0) + value.utf8.count <= 65536 else { throw Stop("文字列上限") }
                stringValues[object,default:""].append(value)
                cpu.x[0] = object
            } else {
                let id = try selector == "stringWithFormat:" ? make(kind) : object
                stringValues[id] = value
                cpu.x[0] = id
            }
        case ("NSMutableString",_): return try foundation(selector,object,"NSString",arg)
        case ("NSString","rangeOfString:"), ("NSString","rangeOfString:options:"),
             ("NSString","rangeOfString:options:range:"):
            let string = try text(object) as NSString
            let query = try text(arg)
            let options = NSString.CompareOptions(rawValue:selector == "rangeOfString:" ? 0 : UInt(bitPattern:second))
            let range = selector.hasSuffix("range:") ? NSRange(location:cpu.x[4],length:cpu.x[5]) : NSRange(location:0,length:string.length)
            guard range.location >= 0, range.length >= 0, range.location <= string.length-range.length,
                  !options.contains(.regularExpression) || (range.length <= 256 && query.utf8.count <= 256) else {
                throw Stop("文字列の検索範囲外")
            }
            let result = string.range(of:query,options:options,range:range)
            cpu.x[0] = result.location
            cpu.x[1] = result.length
        case ("NSString","stringByPaddingToLength:withString:startingAtIndex:"),
             ("NSMutableString","stringByPaddingToLength:withString:startingAtIndex:"):
            guard (0...65536).contains(arg) else { throw Stop("文字列上限") }
            var units = Array(try text(object).utf16.prefix(arg))
            if units.count < arg {
                let pad = Array(try text(second).utf16)
                var offset = cpu.x[4]
                guard pad.indices.contains(offset) else { throw Stop("補完文字列の開始位置が範囲外です") }
                units.reserveCapacity(arg)
                while units.count < arg {
                    units.append(pad[offset])
                    offset += 1
                    if offset == pad.count { offset = 0 }
                }
            }
            let value = String(decoding:units,as:UTF16.self)
            guard value.utf8.count <= 65536 else { throw Stop("文字列上限") }
            cpu.x[0] = try property(value)
        case ("NSString","substringFromIndex:"), ("NSString","substringToIndex:"), ("NSString","substringWithRange:"):
            let string = try text(object) as NSString
            guard (0...string.length).contains(arg) else { throw Stop("部分文字列の範囲外") }
            let start = selector == "substringToIndex:" ? 0 : arg
            let length = selector == "substringWithRange:" ? second : (selector == "substringToIndex:" ? arg : string.length-start)
            guard (0...(string.length-start)).contains(length) else { throw Stop("部分文字列の範囲外") }
            cpu.x[0] = try property(string.substring(with:NSRange(location:start,length:length)))
        case ("NSString","stringByReplacingOccurrencesOfString:withString:"):
            let value = try text(object), pattern = try text(arg), replacement = try text(second)
            guard !pattern.isEmpty else { cpu.x[0] = object; return true }
            guard value.utf8.count <= 65536, replacement.utf8.count <= 65536 else { throw Stop("文字列上限") }
            var result = ""
            var start = value.startIndex
            while let range = value.range(of:pattern,range:start..<value.endIndex) {
                guard range.upperBound > start else { throw Stop("文字列の置換範囲が不正です") }
                result += value[start..<range.lowerBound]
                guard result.utf8.count + replacement.utf8.count <= 65536 else { throw Stop("文字列上限") }
                result += replacement
                start = range.upperBound
            }
            result += value[start...]
            guard result.utf8.count <= min(65536,cpu.remainingTransfer) else { throw Stop("文字列上限") }
            cpu.remainingTransfer -= result.utf8.count
            cpu.x[0] = try property(result)
        case ("NSString","compare:"), ("NSString","caseInsensitiveCompare:"),
             ("NSString","localizedCompare:"), ("NSString","localizedCaseInsensitiveCompare:"):
            guard arg != 0 else { throw Stop("文字列の比較対象がありません") }
            let left = try text(object), right = try text(arg)
            let order:ComparisonResult
            switch selector {
            case "caseInsensitiveCompare:": order = left.caseInsensitiveCompare(right)
            case "localizedCompare:": order = left.localizedCompare(right)
            case "localizedCaseInsensitiveCompare:": order = left.localizedCaseInsensitiveCompare(right)
            default: order = left.compare(right)
            }
            cpu.x[0] = order.rawValue
        case ("NSString","intValue"), ("NSMutableString","intValue"):
            let value = try text(object) as NSString
            cpu.x[0] = Int(UInt32(bitPattern:value.intValue))
        case ("NSString","integerValue"), ("NSMutableString","integerValue"),
             ("NSString","longLongValue"), ("NSMutableString","longLongValue"):
            let value = try text(object) as NSString
            cpu.x[0] = Int(value.longLongValue)
        case ("NSString","lowercaseString"): cpu.x[0] = try property(text(object).lowercased())
        case ("NSString","uppercaseString"): cpu.x[0] = try property(text(object).uppercased())
        case ("NSString","componentsSeparatedByString:"): cpu.x[0] = try property(text(object).components(separatedBy:text(arg)))
        case ("NSString","hasPrefix:"): cpu.x[0] = try text(object).hasPrefix(text(arg)) ? 1 : 0
        case ("NSString","hasSuffix:"): cpu.x[0] = try text(object).hasSuffix(text(arg)) ? 1 : 0
        case ("NSString","containsString:"): cpu.x[0] = try text(object).contains(text(arg)) ? 1 : 0
        case ("NSString","stringByAppendingString:"):
            let value = try text(object) + text(arg)
            guard value.utf8.count < 65536 else { throw Stop("文字列上限") }
            let result = try make("NSString")
            stringValues[result] = value
            cpu.x[0] = result
        case ("NSString","characterAtIndex:"): cpu.x[0] = try guestCharacter(object,at:arg)
        case ("NSString","description"): cpu.x[0] = object
        case ("NSString","length"): cpu.x[0] = try text(object).utf16.count
        case ("NSObject","isEqual:"), ("NSNull","isEqual:"): cpu.x[0] = object == arg ? 1 : 0
        case ("NSObject","description"):
            guard let name = objects[object] else { return false }
            cpu.x[0] = try property("<\(name): 0x\(String(UInt(bitPattern:object),radix:16))>")
        case ("NSObject","hash"), ("NSNull","hash"): cpu.x[0] = object
        case ("NSString","isEqualToString:"), ("NSString","isEqual:"):
            cpu.x[0] = try arg != 0 && text(object) == text(arg) ? 1 : 0
        case ("NSUserDefaults","initWithSuiteName:"):
            // Never use the host defaults or an actual app-group container.
            if arg == 0 {
                if collection.defaults == 0 { collection.defaults = object }
                collection.domains[object] = collection.defaults
            } else {
                let name = try text(arg)
                if collection.suites[name] == nil { collection.suites[name] = object }
                collection.domains[object] = collection.suites[name]
            }
            cpu.x[0] = object
        case ("NSUserDefaults","registerDefaults:"):
            let values = collection.dictionaries[arg] ?? [:]
            try charge(values.count)
            collection.registration.merge(values) { _,new in new }
        case ("NSMutableDictionary","setDictionary:"):
            let values = collection.dictionaries[arg] ?? [:]
            try charge(values.count)
            collection.dictionaries[object] = values
            originalKeys[object] = originalKeys[arg]
        case ("NSMutableDictionary","removeObjectsForKeys:"):
            let keys = try elements(arg)
            guard keys.count <= 4096 else { throw Stop("削除キーの上限") }
            for value in keys {
                let name = try key(value)
                collection.dictionaries[object]?.removeValue(forKey:name)
                originalKeys[object]?.removeValue(forKey:name)
            }
        case ("NSMutableDictionary","addEntriesFromDictionary:"):
            let values = collection.dictionaries[arg] ?? [:]
            try charge(values.count)
            collection.dictionaries[object,default:[:]].merge(values) { _,new in new }
        case ("NSUserDefaults","dictionaryRepresentation"):
            let dictionary = try make("NSDictionary")
            let values = collection.dictionaries[collection.domains[object] ?? object] ?? [:]
            collection.dictionaries[dictionary] = collection.registration.merging(values) { _,new in new }
            cpu.x[0] = dictionary
        case ("NSUserDefaults","synchronize"):
            // Session defaults are written directly to the shared suite store.
            // There is no pending disk write and no host UserDefaults access.
            cpu.x[0] = 1
        case ("NSUserDefaults","standardUserDefaults"):
            if collection.defaults == 0 { collection.defaults = try make(kind) }
            cpu.x[0] = collection.defaults
        case ("NSUserDefaults","setURL:forKey:"):
            let k = try key(second)
            guard arg == 0 || collection.urls[arg] != nil || collection.filePaths[arg] != nil else {
                throw Stop("不正な URL 設定")
            }
            try charge(1)
            collection.dictionaries[collection.domains[object] ?? object,default:[:]][k] = arg == 0 ? nil : arg
        case ("NSUserDefaults","URLForKey:"), ("NSUserDefaults","dataForKey:"),
             ("NSUserDefaults","valueForKey:"), ("NSUserDefaults","objectForKey:"), ("NSUserDefaults","stringForKey:"),
             ("NSUserDefaults","integerForKey:"), ("NSUserDefaults","boolForKey:"),
             ("NSUserDefaults","arrayForKey:"), ("NSUserDefaults","dictionaryForKey:"):
            let k = try key(arg)
            let stored = collection.dictionaries[collection.domains[object] ?? object]?[k] ?? collection.registration[k] ?? 0
            switch selector {
            case "URLForKey:":
                if type(stored) == "NSURL" { cpu.x[0] = stored }
                else if type(stored) == "NSString", let path = try? text(stored), path.hasPrefix("/App/") {
                    cpu.x[0] = try fileURL(path)
                } else { cpu.x[0] = 0 }
            case "dataForKey:": cpu.x[0] = collection.data[stored] == nil ? 0 : stored
            case "integerForKey:": cpu.x[0] = collection.numbers[stored] ?? 0
            case "boolForKey:": cpu.x[0] = (collection.numbers[stored] ?? 0) == 0 ? 0 : 1
            case "arrayForKey:": cpu.x[0] = type(stored).hasSuffix("Array") ? stored : 0
            case "dictionaryForKey:": cpu.x[0] = type(stored).hasSuffix("Dictionary") ? stored : 0
            case "stringForKey:": cpu.x[0] = type(stored) == "NSString" ? stored : 0
            default: cpu.x[0] = stored
            }
        case ("NSUserDefaults","setInteger:forKey:"), ("NSUserDefaults","setBool:forKey:"):
            let number = try make("NSNumber")
            collection.numbers[number] = selector == "setBool:forKey:" ? arg & 1 : arg
            let k = try key(second)
            collection.dictionaries[collection.domains[object] ?? object,default:[:]][k] = number
        case ("NSUserDefaults","removeObjectForKey:"):
            let k = try key(arg)
            collection.dictionaries[collection.domains[object] ?? object]?.removeValue(forKey:k)
        case ("NSConditionLock","initWithCondition:"):
            attributes[object,default:[:]]["condition"] = arg
            cpu.x[0] = object
        case ("NSConditionLock","condition"): cpu.x[0] = attributes[object]?["condition"] ?? 0
        case ("NSConditionLock","lock"), ("NSConditionLock","lockWhenCondition:"),
             ("NSConditionLock","tryLock"), ("NSConditionLock","tryLockWhenCondition:"),
             ("NSConditionLock","lockBeforeDate:"), ("NSConditionLock","lockWhenCondition:beforeDate:"):
            let expected = selector.contains("WhenCondition")
            // A worker must yield its own stack instead of executing a main
            // queue callback with its thread identity and actor context.
            if scheduler.active != nil, selector == "lock" || selector == "lockWhenCondition:",
               attributes[object]?["held"] == 1 || (expected && (attributes[object]?["condition"] ?? 0) != arg) {
                try parkWorker { guest in
                    guard guest.attributes[object]?["held"] != 1,
                          !expected || (guest.attributes[object]?["condition"] ?? 0) == arg else { return nil }
                    guest.attributes[object,default:[:]]["held"] = 1
                    return 1
                }
                break
            }
            if selector == "lockWhenCondition:", attributes[object]?["held"] != 1,
               (attributes[object]?["condition"] ?? 0) != arg {
                try cooperateUntilSignalled(object,condition:arg)
            }
            let available = attributes[object]?["held"] != 1 &&
                (!expected || (attributes[object]?["condition"] ?? 0) == arg)
            if available { attributes[object,default:[:]]["held"] = 1 }
            else if !selector.hasPrefix("try") {
                let timeout = selector == "lockBeforeDate:" ? arg : second
                guard selector.lowercased().hasSuffix("beforedate:"), let limit = collection.dates[timeout],
                      limit <= Date().timeIntervalSinceReferenceDate else {
                    throw Stop("NSConditionLock の待機には別の実行スレッドが必要です")
                }
            }
            cpu.x[0] = available ? 1 : 0
        case ("NSConditionLock","unlock"), ("NSConditionLock","unlockWithCondition:"):
            guard attributes[object]?["held"] == 1 else { throw Stop("未取得の NSConditionLock") }
            if selector == "unlockWithCondition:" { attributes[object]?["condition"] = arg }
            attributes[object]?["held"] = 0
            scheduler.needsPoll = true
        case ("NSCondition","wait"), ("NSCondition","signal"), ("NSCondition","broadcast"):
            try foundationCondition(object,selector)
        case ("NSCondition","setName:"), ("NSConditionLock","setName:"), ("NSLock","setName:"), ("NSRecursiveLock","setName:"):
            attributes[object,default:[:]]["name"] = try arg == 0 ? 0 : property(text(arg))
        case ("NSCondition","name"), ("NSConditionLock","name"), ("NSLock","name"), ("NSRecursiveLock","name"):
            cpu.x[0] = attributes[object]?["name"] ?? 0
        case ("NSCondition","lock"), ("NSCondition","unlock"),
             ("NSLock","lock"), ("NSLock","tryLock"), ("NSLock","unlock"),
             ("NSRecursiveLock","lock"), ("NSRecursiveLock","tryLock"), ("NSRecursiveLock","unlock"):
            try recursiveLock(object,lock:selector != "unlock",attempt:selector == "tryLock",recursive:kind == "NSRecursiveLock")
        case ("NSLocale","preferredLanguages"):
            cpu.x[0] = try property(Locale.preferredLanguages)
        case ("NSLocale","currentLocale"),("NSLocale","autoupdatingCurrentLocale"):
            let locale = try make("NSLocale")
            attributes[locale] = ["localeIdentifier":try property(Locale.current.identifier)]
            cpu.x[0] = locale
        case ("NSLocale","localeWithLocaleIdentifier:"), ("NSLocale","initWithLocaleIdentifier:"):
            let locale = try selector.hasPrefix("init") ? object : make(kind)
            attributes[locale] = ["localeIdentifier":arg]
            cpu.x[0] = locale
        case ("NSLocale","objectForKey:"):
            let key = try guestStringKey(arg)
            let locale = NSLocale(localeIdentifier:try text(attributes[object]?["localeIdentifier"] ?? 0))
            let options:[String:NSLocale.Key] = [
                "CountryCode":.countryCode,"LanguageCode":.languageCode,"ScriptCode":.scriptCode,
                "VariantCode":.variantCode,"Identifier":.identifier,"CurrencyCode":.currencyCode,
                "CurrencySymbol":.currencySymbol,"UsesMetricSystem":.usesMetricSystem,
                "DecimalSeparator":.decimalSeparator,"GroupingSeparator":.groupingSeparator,
                "MeasurementSystem":.measurementSystem
            ]
            guard let option = options.first(where:{ key.hasSuffix($0.key) || key.hasSuffix($0.key+"Key") })?.value
            else { throw Stop("未対応のロケール項目 " + key) }
            cpu.x[0] = try property(locale.object(forKey:option))
        case ("NSLocale","countryCode"), ("NSLocale","languageCode"), ("NSLocale","scriptCode"):
            let locale = Locale(identifier:try text(attributes[object]?["localeIdentifier"] ?? 0))
            switch selector {
            case "countryCode": cpu.x[0] = try property(locale.region?.identifier)
            case "languageCode": cpu.x[0] = try property(locale.language.languageCode?.identifier)
            default: cpu.x[0] = try property(locale.language.script?.identifier)
            }
        case ("NSLocale","localeIdentifier"):
            cpu.x[0] = attributes[object]?["localeIdentifier"] ?? 0
        case ("NSNotificationCenter","defaultCenter"):
            if collection.center == 0 { collection.center = try make(kind) }
            cpu.x[0] = collection.center
        case ("NSNotificationCenter","addObserver:selector:name:object:"):
            guard object == collection.center, collection.observers.count < 4096 else { throw Stop("通知登録上限") }
            let name = try cpu.x[4] == 0 ? nil : notificationKey(cpu.x[4]).name
            collection.observers.append((arg,second,name,cpu.x[5]))
        case ("NSNotificationCenter","addObserverForName:object:queue:usingBlock:"):
            guard object == collection.center, collection.observers.count < 4096 else { throw Stop("通知登録上限") }
            let name = try arg == 0 ? nil : notificationKey(arg).name
            let (entry,copy) = try copyGuestBlock(cpu.x[5])
            let token = try make("NSObject")
            attributes[token] = ["block":copy,"queue":cpu.x[4]]
            collection.observers.append((token,entry,name,second))
            cpu.x[0] = token
        case ("NSNotificationCenter","postNotificationName:object:userInfo:"), ("NSNotificationCenter","postNotificationName:object:"):
            guard object == collection.center, arg != 0 else { throw Stop("通知の送信先または名前が不正です") }
            let (name,importedName) = try notificationKey(arg)
            let notification = try make("NSNotification")
            attributes[notification] = ["name":arg,"object":second,"userInfo":selector.hasSuffix("userInfo:") ? cpu.x[4] : 0]
            var queued = [(block:Int,queue:Int)]()
            for observer in collection.observers where (observer.name == nil || observer.name == name || observer.name == importedName)
                    && (observer.sender == 0 || observer.sender == second) {
                if let copy = attributes[observer.target]?["block"] {
                    let queue = attributes[observer.target]?["queue"] ?? 0
                    if queue == 0 || queue == currentQueue || (queue == mainOperationQueue && !inBackgroundBlock) {
                        try runBlockHelper(observer.action,copy,notification)
                    } else {
                        guard type(queue) == "NSOperationQueue" else { throw Stop("通知先の操作キューが不正です") }
                        // Keep the callback alive even if another observer removes its token.
                        queued.append((try copyGuestBlock(copy).1,queue))
                    }
                } else if let cls = classIDs[type(observer.target)] {
                    let action = try selectorName(observer.action)
                    guard let method = try inheritedMethod(cls,action,isClass:classes[observer.target] != nil) else {
                        throw Stop("通知の受信メソッドが見つかりません")
                    }
                    try runBlockHelper(method,observer.target,observer.action,notification)
                } else { throw Stop("通知の受信クラスが見つかりません") }
            }
            if !queued.isEmpty { try deliverQueuedNotifications(queued,notification) }
        case ("NSNotification","name"):
            let ref = attributes[object]?["name"] ?? 0
            if let cached = attributes[object]?["nameString"] { cpu.x[0] = cached }
            else if let key = try image.imports[ref] == nil ? nil : notificationKey(ref), key.symbol != nil {
                let value = try modelText(key.name)
                attributes[object]?["nameString"] = value
                cpu.x[0] = value
            } else { cpu.x[0] = ref }
        case ("NSNotification","object"), ("NSNotification","userInfo"):
            cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("NSNotificationCenter","removeObserver:"), ("NSNotificationCenter","removeObserver:name:object:"):
            let scoped = selector == "removeObserver:name:object:"
            let key = try scoped && second != 0 ? notificationKey(second) : nil
            let sender = scoped ? cpu.x[4] : 0
            let before = collection.observers.count
            collection.observers.removeAll { observer in
                guard observer.target == arg, sender == 0 || sender == observer.sender else { return false }
                guard let key else { return true }
                return observer.name == key.name || (key.symbol != nil && observer.name == key.symbol)
            }
            if before != collection.observers.count, let copy = attributes[arg]?["block"],
               !collection.observers.contains(where:{ $0.target == arg }) {
                try releaseCopiedBlock(copy)
                attributes[arg] = nil
            }
        case ("UNUserNotificationCenter","currentNotificationCenter"):
            if notificationCenter == 0 { notificationCenter = try make(kind) }
            cpu.x[0] = notificationCenter
        case ("UNUserNotificationCenter","removeAllDeliveredNotifications"),
             ("UNUserNotificationCenter","removeDeliveredNotificationsWithIdentifiers:"),
             ("UNUserNotificationCenter","getDeliveredNotificationsWithCompletionHandler:"),
             ("UNUserNotificationCenter","removeAllPendingNotificationRequests"),
             ("UNUserNotificationCenter","removePendingNotificationRequestsWithIdentifiers:"),
             ("UNUserNotificationCenter","getPendingNotificationRequestsWithCompletionHandler:"):
            // Snapshot the guest's selected store at the time of the call.
            guard object != 0, object == notificationCenter else { throw Stop("通知センターが不正です") }
            let delivered = selector.contains("Delivered")
            var store = delivered ? collection.deliveredNotifications : collection.pendingNotifications
            if selector.hasPrefix("removeAll") {
                store.removeAll()
            } else if selector.hasPrefix("remove") {
                guard let ids = collection.arrays[arg], ids.count <= 4096 else {
                    throw Stop("通知の識別子リストが不正です")
                }
                let names = try ids.map { try text($0) }
                for name in names { store[name] = nil }
            } else {
                let snapshot = try make("NSArray")
                collection.arrays[snapshot] = store.sorted { $0.key < $1.key }.map { $0.value }
                try enqueueCallback(arg,argument:snapshot)
                return true
            }
            if delivered { collection.deliveredNotifications = store }
            else { collection.pendingNotifications = store }
            cpu.x[0] = 0
        case ("UILargeContentViewerInteraction","initWithDelegate:"):
            attributes[object,default:[:]]["delegate"] = arg
            cpu.x[0] = object
        case ("UILargeContentViewerInteraction","delegate"): cpu.x[0] = attributes[object]?["delegate"] ?? 0
        case ("UILargeContentViewerInteraction","view"): cpu.x[0] = attributes[object]?["interactionView"] ?? 0
        case ("UILargeContentViewerInteraction","isEnabled"): cpu.x[0] = 0
        case ("UNUserNotificationCenter","setDelegate:"):
            attributes[object,default:[:]]["delegate"] = arg
        case ("UIApplication","delegate"), ("UIWindowScene","delegate"), ("UNUserNotificationCenter","delegate"):
            cpu.x[0] = attributes[object]?["delegate"] ?? 0
        case ("UIApplication","setApplicationIconBadgeNumber:"):
            attributes[object,default:[:]]["applicationIconBadgeNumber"] = max(0,arg)
        case ("UIApplication","applicationIconBadgeNumber"):
            cpu.x[0] = attributes[object]?["applicationIconBadgeNumber"] ?? 0
        case ("UIApplication","applicationState"), ("UIWindowScene","activationState"):
            cpu.x[0] = applicationState
        case ("UIColor","colorWithDynamicProvider:"), ("UIColor","initWithDynamicProvider:"):
            let value = try selector.hasPrefix("init") ? object : make(kind)
            let (entry,copy) = try copyGuestBlock(arg)
            attributes[value,default:[:]]["provider"] = entry
            attributes[value,default:[:]]["context"] = copy
            cpu.x[0] = value
        case ("UIColor","resolvedColorWithTraitCollection:"):
            cpu.x[0] = try resolvedColor(object,traits:arg)
        case ("UIColor","colorWithRed:green:blue:alpha:"), ("UIColor","initWithRed:green:blue:alpha:"),
             ("UIColor","colorWithWhite:alpha:"), ("UIColor","initWithWhite:alpha:"),
             ("UIColor","colorWithAlphaComponent:"):
            let fp = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
            let components:[Double]
            if selector.contains("White:") { components = [fp[0],fp[0],fp[0],fp[1]] }
            else if selector == "colorWithAlphaComponent:" {
                guard var original = colorComponents(try resolvedColor(object)) else { throw Stop("未対応のカラー形式です") }
                original[3] = fp[0]
                components = original
            } else { components = fp }
            guard components.allSatisfy({ $0.isFinite }) else { throw Stop("カラー値が不正です") }
            let ref = try selector.hasPrefix("init") ? object : make("UIColor")
            collection.rgba[ref] = components
            cpu.x[0] = ref
        case ("UIColor","getRed:green:blue:alpha:"):
            guard let values = colorComponents(try resolvedColor(object)) else { cpu.x[0] = 0; return true }
            for i in 0..<4 where cpu.x[2+i] != 0 {
                try cpu.write(cpu.x[2+i],Int(truncatingIfNeeded:values[i].bitPattern),8)
            }
            cpu.x[0] = 1
        case ("UIColor","CGColor"):
            let color = try resolvedColor(object)
            guard let rgba = colorComponents(color) else { throw Stop("未対応の CGColor 形式") }
            if attributes[color]?["CGColor"] == nil {
                let ref = try make("CGColor")
                collection.rgba[ref] = rgba
                attributes[color,default:[:]]["CGColor"] = ref
            }
            cpu.x[0] = attributes[color]?["CGColor"] ?? 0
        case ("UIColor","colorWithCGColor:"), ("UIColor","initWithCGColor:"):
            if arg == 0 { cpu.x[0] = 0; return true }
            guard let rgba = collection.rgba[arg], type(arg) == "CGColor" else { throw Stop("不明な CGColor") }
            let ref = try selector.hasPrefix("init") ? object : make("UIColor")
            collection.rgba[ref] = rgba
            attributes[ref,default:[:]]["CGColor"] = arg
            cpu.x[0] = ref
        case ("UIColor","copy"), ("UIColor","copyWithZone:"): cpu.x[0] = object
        case ("UIFont","systemFontOfSize:"), ("UIFont","boldSystemFontOfSize:"),
             ("UIFont","systemFontOfSize:weight:"), ("UIFont","italicSystemFontOfSize:"):
            let size = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            let weight = selector.hasSuffix("weight:") ? Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[1])) :
                (selector.hasPrefix("bold") ? 0.4 : 0)
            guard size.isFinite, (0...4096).contains(size), weight.isFinite else { throw Stop("フォント値が不正です") }
            let font = try make("UIFont")
            attributes[font] = ["size":Int(truncatingIfNeeded:(size == 0 ? 17.0 : size).bitPattern),
                                "weight":Int(truncatingIfNeeded:weight.bitPattern),
                                "italic":selector.hasPrefix("italic") ? 1 : 0]
            cpu.x[0] = font
        case ("UIFont","pointSize"):
            cpu.fp[0] = attributes[object]?["size"] ?? Int(17.0.bitPattern)
            cpu.fpHigh[0] = 0
        case ("UIFont","copy"), ("UIFont","copyWithZone:"): cpu.x[0] = object
        case ("UIButton","imageView"):
            cpu.x[0] = try buttonImageView(object)
        case ("UIButton","setBackgroundImage:forState:"):
            let state = cpu.x[3]
            guard state & ~0xf == 0, arg == 0 || pictures[arg] != nil else { throw Stop("不正なボタン背景画像") }
            attributes[object,default:[:]]["buttonBackground"+String(state)] = arg == 0 ? nil : arg
            cpu.x[0] = 0
        case ("UIButton","backgroundImageForState:"), ("UIButton","currentBackgroundImage"):
            let state = selector == "currentBackgroundImage" ? (attributes[object]?["controlState"] ?? 0) : arg
            cpu.x[0] = attributes[object]?["buttonBackground"+String(state)] ?? attributes[object]?["buttonBackground0"] ?? 0
        case ("UIButton","setImage:forState:"):
            let state = cpu.x[3]
            guard state & ~0xf == 0, arg == 0 || pictures[arg] != nil else { throw Stop("不正なボタン画像") }
            attributes[object,default:[:]]["buttonImage"+String(state)] = arg == 0 ? nil : arg
            try refreshButtonImage(object)
        case ("UIButton","imageForState:"), ("UIButton","currentImage"):
            let state = selector == "currentImage" ? (attributes[object]?["controlState"] ?? 0) : arg
            cpu.x[0] = attributes[object]?["buttonImage"+String(state)] ?? attributes[object]?["buttonImage0"] ?? 0
        case ("UIView","setTintColor:"):
            attributes[object,default:[:]]["tintColor"] = arg == 0 ? nil : arg
        case ("UIView","tintColor"):
            var current = object
            for _ in 0..<128 {
                if let tint = attributes[current]?["tintColor"] { cpu.x[0] = tint; return true }
                guard let next = attributes[current]?["superview"] ?? attributes[current]?["buttonOwner"] else { break }
                current = next
            }
            if collection.defaultTint == 0 {
                collection.defaultTint = try make("systemBlueColor")
                namedColors.insert(collection.defaultTint)
            }
            cpu.x[0] = collection.defaultTint
        case ("UIButton","titleLabel"):
            if attributes[object]?["titleLabel"] == nil {
                let label = try make("UILabel")
                attributes[label] = ["buttonOwner":object]
                attributes[object,default:[:]]["titleLabel"] = label
            }
            cpu.x[0] = attributes[object]?["titleLabel"] ?? 0
        case ("UILabel","preferredMaxLayoutWidth"):
            cpu.fp[0] = attributes[object]?["preferredMaxLayoutWidth"] ?? 0
            cpu.fpHigh[0] = 0
        case ("UILabel","setPreferredMaxLayoutWidth:"):
            let width = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard width.isFinite, width >= 0 else { throw Stop("ラベルの幅が不正です") }
            if (attributes[object]?["preferredMaxLayoutWidth"] ?? 0) != cpu.fp[0] {
                attributes[object,default:[:]]["preferredMaxLayoutWidth"] = cpu.fp[0]
                requestViewLayout(object)
                if let parent = attributes[object]?["superview"] { requestViewLayout(parent) }
            }
        case ("UILabel","setLineBreakMode:"), ("UILabel","setNumberOfLines:"),
             ("UILabel","setAdjustsFontSizeToFitWidth:"), ("UILabel","setMinimumScaleFactor:"),
             ("UILabel","lineBreakMode"), ("UILabel","numberOfLines"),
             ("UILabel","adjustsFontSizeToFitWidth"), ("UILabel","minimumScaleFactor"):
            let view = attributes[object]?["buttonOwner"] ?? object
            var label = labels[view] ?? GuestLabel()
            switch selector {
            case "setNumberOfLines:":
                guard (0...8192).contains(arg) else { throw Stop("行数の上限") }
                label.lines = arg
            case "setLineBreakMode:":
                guard (0...5).contains(arg) else { throw Stop("改行モードが不正です") }
                label.lineBreakMode = arg
            case "setAdjustsFontSizeToFitWidth:": label.adjustsFontSize = arg & 1 != 0
            case "setMinimumScaleFactor:":
                let scale = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard scale.isFinite else { throw Stop("フォントの倍率が不正です") }
                label.minimumScale = min(1,max(0,scale))
            case "numberOfLines": cpu.x[0] = label.lines
            case "lineBreakMode": cpu.x[0] = label.lineBreakMode
            case "adjustsFontSizeToFitWidth": cpu.x[0] = label.adjustsFontSize ? 1 : 0
            default: cpu.fp[0] = Int(label.minimumScale.bitPattern); cpu.fpHigh[0] = 0
            }
            if selector.hasPrefix("set") { labels[view] = label }
        case ("UIView","setBounds:"):
            try layerGeometry(selector,attributes[object]?["layer"] ?? object)
        case ("UIView","isDescendantOfView:"):
            cpu.x[0] = try isDescendant(object,of:arg) ? 1 : 0
        case ("UIView","convertPoint:toView:"), ("UIView","convertPoint:fromView:"),
             ("UIView","convertRect:toView:"), ("UIView","convertRect:fromView:"):
            try convertViewCoordinates(selector,object,arg)
        case ("UIView","sizeThatFits:"), ("UIView","sizeToFit"),
             ("UIButton","intrinsicContentSize"), ("UIButton","sizeThatFits:"), ("UIButton","sizeToFit"),
             ("UILabel","intrinsicContentSize"), ("UIImageView","intrinsicContentSize"),
             ("UIView","intrinsicContentSize"), ("UILabel","sizeThatFits:"),
             ("UIImageView","sizeThatFits:"), ("UILabel","sizeToFit"), ("UIImageView","sizeToFit"):
            let limit = selector == "sizeThatFits:" ? Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])) : nil
            var value:(width:Double,height:Double) = (0,0)
            if selector == "sizeToFit", let cls = classIDs[type(object)],
               let method = try inheritedMethod(cls,"sizeThatFits:",isClass:false) {
                // Preserve the guest's sizing override and the existing frame origin.
                readViewFrame(object,bounds:true)
                cpu.fp[0] = cpu.fp[2]
                cpu.fp[1] = cpu.fp[3]
                try runBlockHelper(method,object,registerSelector("sizeThatFits:"),captureSize:{ value = ($0,$1) })
                guard value.width.isFinite, value.height.isFinite else { throw Stop("ビュー寸法が不正です") }
            } else if kind == "UIView", selector != "intrinsicContentSize" {
                let rect = viewFrames[object] ?? labels[object]?.rect ?? [0,0,0,0]
                value = (rect[2],rect[3])
            } else { value = try guestIntrinsicSize(object,kind:kind,limit:limit) }
            if selector == "sizeToFit" {
                readViewFrame(object,bounds:false)
                cpu.fp[2] = Int(max(0,value.width).bitPattern)
                cpu.fp[3] = Int(max(0,value.height).bitPattern)
                try storeViewFrame(object,kind:kind)
                return true
            }
            cpu.fp[0] = Int(bitPattern:UInt(value.width.bitPattern))
            cpu.fp[1] = Int(bitPattern:UInt(value.height.bitPattern))
            cpu.fpHigh[0] = 0
            cpu.fpHigh[1] = 0
        case ("UILabel","setTextColor:"):
            attributes[object,default:[:]]["textColor"] = arg
            let view = attributes[object]?["buttonOwner"] ?? object
            labels[view,default:GuestLabel()].color = try arg == 0 ? GuestLabel().color : displayColor(arg)
        case ("UILabel","textColor"): cpu.x[0] = attributes[object]?["textColor"] ?? 0
        case ("UILabel","setText:"):
            labels[object,default:GuestLabel()].text = try arg == 0 ? "" : text(arg)
            attributes[object,default:[:]]["text"] = arg
        case ("UILabel","text"): cpu.x[0] = attributes[object]?["text"] ?? 0
        case ("UILabel","setTextAlignment:"): labels[object,default:GuestLabel()].alignment = arg
        case ("UILabel","textAlignment"): cpu.x[0] = labels[object]?.alignment ?? 0
        case ("UILabel","setFont:"):
            guard arg == 0 || type(arg) == "UIFont" else { throw Stop("未対応のフォント") }
            attributes[object,default:[:]]["font"] = arg
            let view = attributes[object]?["buttonOwner"] ?? object
            let size = attributes[arg]?["size"] ?? Int(17.0.bitPattern)
            labels[view,default:GuestLabel()].fontSize = min(160, max(1, Double(bitPattern:UInt64(truncatingIfNeeded:size))))
            labels[view]?.bold = Double(bitPattern:UInt64(truncatingIfNeeded:attributes[arg]?["weight"] ?? 0)) >= 0.3
        case ("UILabel","font"):
            if attributes[object]?["font"] == nil {
                let font = try make("UIFont")
                let view = attributes[object]?["buttonOwner"] ?? object
                attributes[font] = ["size":Int((labels[view]?.fontSize ?? 17.0).bitPattern)]
                attributes[object,default:[:]]["font"] = font
            }
            cpu.x[0] = attributes[object]?["font"] ?? 0
        case ("UIButton","adjustsImageWhenHighlighted"), ("UIButton","adjustsImageWhenDisabled"),
             ("UIButton","showsTouchWhenHighlighted"):
            cpu.x[0] = attributes[object]?[selector] ?? (selector == "showsTouchWhenHighlighted" ? 0 : 1)
        case ("UIButton","setAdjustsImageWhenHighlighted:"), ("UIButton","setAdjustsImageWhenDisabled:"),
             ("UIButton","setShowsTouchWhenHighlighted:"):
            let key = selector.dropFirst(3).prefix(1).lowercased() + selector.dropFirst(4).dropLast()
            attributes[object,default:[:]][key] = arg & 1
        case ("UIButton","contentRectForBounds:"), ("UIButton","titleRectForContentRect:"),
             ("UIButton","imageRectForContentRect:"):
            try buttonRect(object,selector)
        case ("UIButton","setImageEdgeInsets:"), ("UIButton","setTitleEdgeInsets:"):
            let key = selector == "setImageEdgeInsets:" ? "imageEdgeInsets" : "titleEdgeInsets"
            let values = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
            guard values.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("ボタン余白の値が不正です") }
            for i in 0..<4 { attributes[object,default:[:]][key+String(i)] = cpu.fp[i] }
            attributes[object,default:[:]]["layoutDirty"] = 1
        case ("UIButton","imageEdgeInsets"), ("UIButton","titleEdgeInsets"):
            for i in 0..<4 {
                cpu.fp[i] = attributes[object]?[selector+String(i)] ?? 0
                cpu.fpHigh[i] = 0
            }
        case ("UIButton","setContentEdgeInsets:"):
            let values = cpu.fp.prefix(4).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
            guard values.allSatisfy({ $0.isFinite && abs($0) < 100000 }) else { throw Stop("ボタン余白の値が不正です") }
            labels[object,default:GuestLabel()].contentInsets = values
        case ("UIButton","contentEdgeInsets"):
            let values = labels[object]?.contentInsets ?? [0,0,0,0]
            for i in 0..<4 {
                cpu.fp[i] = Int(truncatingIfNeeded:values[i].bitPattern)
                cpu.fpHigh[i] = 0
            }
        case ("UIButton","setContentHorizontalAlignment:"), ("UIControl","setContentHorizontalAlignment:"):
            guard (0...5).contains(arg) else { throw Stop("コントロールの横方向の配置が不正です") }
            attributes[object,default:[:]]["horizontalAlignment"] = arg
            if kind == "UIButton" { labels[object]?.alignment = buttonTextAlignment(object) }
        case ("UIButton","contentHorizontalAlignment"), ("UIControl","contentHorizontalAlignment"):
            cpu.x[0] = attributes[object]?["horizontalAlignment"] ?? 0
        case ("UIButton","setContentVerticalAlignment:"), ("UIControl","setContentVerticalAlignment:"):
            guard (0...3).contains(arg) else { throw Stop("コントロールの縦方向の配置が不正です") }
            attributes[object,default:[:]]["verticalAlignment"] = arg
        case ("UIButton","contentVerticalAlignment"), ("UIControl","contentVerticalAlignment"):
            cpu.x[0] = attributes[object]?["verticalAlignment"] ?? 0
        case ("UIButton","state"), ("UIControl","state"):
            cpu.x[0] = attributes[object]?["controlState"] ?? 0
        case ("UIButton","isEnabled"), ("UIControl","isEnabled"),
             ("UIButton","isSelected"), ("UIControl","isSelected"),
             ("UIButton","isHighlighted"), ("UIControl","isHighlighted"),
             ("UIButton","setEnabled:"), ("UIControl","setEnabled:"),
             ("UIButton","setSelected:"), ("UIControl","setSelected:"),
             ("UIButton","setHighlighted:"), ("UIControl","setHighlighted:"):
            let bit = selector.contains("Enabled") ? 2 : selector.contains("Selected") ? 4 : 1
            let state = attributes[object]?["controlState"] ?? 0
            if selector.hasPrefix("set") {
                let active = (arg & 255 != 0) != (bit == 2)
                attributes[object,default:[:]]["controlState"] = active ? state | bit : state & ~bit
                if attributes[object]?["imageView"] != nil { try refreshButtonImage(object) }
                if attributes[object]?["hasTitleStates"] == 1 {
                    try refreshAttributedButtonTitle(object)
                }
            } else { cpu.x[0] = (state & bit != 0) != (bit == 2) ? 1 : 0 }
        case ("UIView","setAutoresizingMask:"), ("UIButton","setAutoresizingMask:"),
             ("UILabel","setAutoresizingMask:"), ("UIControl","setAutoresizingMask:"),
             ("UIScrollView","setAutoresizingMask:"), ("UIImageView","setAutoresizingMask:"),
             ("UIWindow","setAutoresizingMask:"):
            attributes[object,default:[:]]["autoresizingMask"] = arg & 63
        case ("UIView","autoresizingMask"), ("UIButton","autoresizingMask"),
             ("UILabel","autoresizingMask"), ("UIControl","autoresizingMask"),
             ("UIScrollView","autoresizingMask"), ("UIImageView","autoresizingMask"),
             ("UIWindow","autoresizingMask"):
            cpu.x[0] = attributes[object]?["autoresizingMask"] ?? 0
        case ("UIView","setAutoresizesSubviews:"), ("UIWindow","setAutoresizesSubviews:"),
             ("UIButton","setAutoresizesSubviews:"), ("UIScrollView","setAutoresizesSubviews:"):
            attributes[object,default:[:]]["autoresizesSubviews"] = arg & 1
        case ("UIView","autoresizesSubviews"), ("UIWindow","autoresizesSubviews"),
             ("UIButton","autoresizesSubviews"), ("UIScrollView","autoresizesSubviews"):
            cpu.x[0] = attributes[object]?["autoresizesSubviews"] ?? 1
        case ("UIView","setUserInteractionEnabled:"), ("UIWindow","setUserInteractionEnabled:"),
             ("UILabel","setUserInteractionEnabled:"), ("UIButton","setUserInteractionEnabled:"),
             ("UIControl","setUserInteractionEnabled:"), ("UIScrollView","setUserInteractionEnabled:"),
             ("UIImageView","setUserInteractionEnabled:"):
            attributes[object,default:[:]]["interaction"] = arg & 1
        case ("UIView","isUserInteractionEnabled"), ("UIWindow","isUserInteractionEnabled"),
             ("UILabel","isUserInteractionEnabled"), ("UIButton","isUserInteractionEnabled"),
             ("UIControl","isUserInteractionEnabled"), ("UIScrollView","isUserInteractionEnabled"),
             ("UIImageView","isUserInteractionEnabled"):
            cpu.x[0] = attributes[object]?["interaction"] ?? (["UILabel","UIImageView"].contains(kind) ? 0 : 1)
        case ("UIView","backgroundColor"), ("UIWindow","backgroundColor"), ("UILabel","backgroundColor"),
             ("UIButton","backgroundColor"), ("UIControl","backgroundColor"), ("UIScrollView","backgroundColor"),
             ("UIImageView","backgroundColor"):
            cpu.x[0] = attributes[object]?["setBackgroundColor:"] ?? 0
        case ("UIView","setBackgroundColor:"), ("UIWindow","setBackgroundColor:"), ("UILabel","setBackgroundColor:"),
             ("UIButton","setBackgroundColor:"), ("UIControl","setBackgroundColor:"), ("UIScrollView","setBackgroundColor:"),
             ("UIImageView","setBackgroundColor:"):
            attributes[object,default:[:]][selector] = arg
        case ("UIView","layer"), ("UIWindow","layer"), ("UILabel","layer"), ("UIButton","layer"),
             ("UIControl","layer"), ("UIScrollView","layer"), ("UIImageView","layer"):
            cpu.x[0] = try backingLayer(object)
        case ("CALayer","masksToBounds"), ("CALayer","setMasksToBounds:"):
            let owner = attributes[object]?["owner"] ?? object
            if selector == "masksToBounds" { cpu.x[0] = clipsChildren(owner) ? 1 : 0 }
            else { attributes[owner,default:[:]]["clip"] = arg & 1 }
        case ("UIView","clipsToBounds"), ("UILabel","clipsToBounds"), ("UIButton","clipsToBounds"),
             ("UIScrollView","clipsToBounds"), ("UIWindow","clipsToBounds"), ("UIControl","clipsToBounds"),
             ("UIImageView","clipsToBounds"), ("UICollectionView","clipsToBounds"), ("UITableView","clipsToBounds"):
            cpu.x[0] = clipsChildren(object) ? 1 : 0
        case ("UIView","setClipsToBounds:"), ("UILabel","setClipsToBounds:"), ("UIButton","setClipsToBounds:"),
             ("UIScrollView","setClipsToBounds:"), ("UIWindow","setClipsToBounds:"), ("UIControl","setClipsToBounds:"),
             ("UIImageView","setClipsToBounds:"), ("UICollectionView","setClipsToBounds:"), ("UITableView","setClipsToBounds:"):
            attributes[object,default:[:]]["clip"] = arg & 1
        case ("CALayer","setAllowsGroupOpacity:"), ("CALayer","setAllowsEdgeAntialiasing:"):
            let key = selector == "setAllowsGroupOpacity:" ? "allowsGroupOpacity" : "allowsEdgeAntialiasing"
            attributes[object,default:[:]][key] = arg & 1
        case ("CALayer","allowsGroupOpacity"), ("CALayer","allowsEdgeAntialiasing"):
            let group = selector == "allowsGroupOpacity"
            let setting = info[group ? "UIViewGroupOpacity" : "UIViewEdgeAntialiasing"] as? Bool
            cpu.x[0] = attributes[object]?[selector] ?? ((setting ?? group) ? 1 : 0)
        case ("CALayer","delegate"): cpu.x[0] = attributes[object]?["delegate"] ?? 0
        case ("CALayer","setDelegate:"): attributes[object,default:[:]]["delegate"] = arg
        case ("CALayer","superlayer"):
            if let view = attributes[object]?["owner"], let parent = attributes[view]?["superview"] {
                cpu.x[0] = try backingLayer(parent)
            } else { cpu.x[0] = attributes[object]?["layerParent"] ?? 0 }
        case ("CALayer","sublayers"):
            let subviews = attributes[object]?["owner"].flatMap { children[$0] } ?? []
            let extras = layerChildren[object] ?? []
            guard !subviews.isEmpty || !extras.isEmpty else {
                cpu.x[0] = 0
                return true
            }
            try charge(subviews.count+extras.count)
            let list = try make("NSArray")
            collection.arrays[list] = try mixedSublayers(object,subviews,extras)
            cpu.x[0] = list
        case ("CALayer","frame"), ("CALayer","bounds"):
            readViewFrame(attributes[object]?["owner"] ?? object,bounds:selector == "bounds")
        case ("CALayer","setFrame:"):
            let view = attributes[object]?["owner"] ?? object
            try storeViewFrame(view,kind:type(view))
        case ("CALayer","isHidden"), ("CALayer","setHidden:"):
            let view = attributes[object]?["owner"] ?? object
            if selector == "isHidden" { cpu.x[0] = attributes[view]?["setHidden:"] ?? 0 }
            else { attributes[view,default:[:]]["setHidden:"] = arg }
        case ("UIViewController","initWithNibName:bundle:"), ("UINavigationController","initWithNibName:bundle:"),
             ("UITabBarController","initWithNibName:bundle:"), ("UICollectionViewController","initWithNibName:bundle:"),
             ("UITableViewController","initWithNibName:bundle:"):
            guard arg == 0 else { throw Stop("名前付きの NIB ファイルは未対応です") }
            if kind == "UINavigationController" { navigation.stacks[object] = []; invalidateEmbeddedNavigation(object) }
            if second != 0 { attributes[object,default:[:]]["nibBundle"] = second }
            cpu.x[0] = object
        // Web content has no backing browser in this interpreter. The guest's
        // store starts empty and is isolated from all host website data.
        case ("WKWebsiteDataStore","defaultDataStore"):
            if collection.websiteStore == 0 { collection.websiteStore = try make(kind) }
            cpu.x[0] = collection.websiteStore
        case ("WKWebsiteDataStore","nonPersistentDataStore"):
            cpu.x[0] = try make(kind)
        case ("WKWebsiteDataStore","httpCookieStore"):
            if let store = attributes[object]?[selector] { cpu.x[0] = store }
            else {
                let store = try make("WKHTTPCookieStore")
                attributes[object,default:[:]][selector] = store
                cpu.x[0] = store
            }
        case ("WKHTTPCookieStore","getAllCookies:"):
            let empty = try make("NSArray")
            collection.arrays[empty] = []
            try enqueueMainCompletion(arg,argument:empty)
        case ("WKHTTPCookieStore","addObserver:"), ("WKHTTPCookieStore","removeObserver:"):
            // This read-only guest store can never change or notify an observer.
            cpu.x[0] = 0
        case ("WKWebsiteDataStore","allWebsiteDataTypes"):
            let set = try make("NSSet")
            collection.arrays[set] = []
            cpu.x[0] = set
        case ("WKWebsiteDataStore","fetchDataRecordsOfTypes:completionHandler:"):
            let records = try make("NSArray")
            collection.arrays[records] = []
            try enqueueMainCompletion(second,argument:records)
        case ("WKWebsiteDataStore","removeDataOfTypes:forDataRecords:completionHandler:"),
             ("WKWebsiteDataStore","removeDataOfTypes:modifiedSince:completionHandler:"):
            if cpu.x[4] != 0 { try enqueueMainCompletion(cpu.x[4]) }
        case ("UIApplication","connectedScenes"), ("UIApplication","openSessions"):
            let set = try make("NSSet")
            let value = selector == "connectedScenes" ? connectedScene : attributes[connectedScene]?["session"] ?? 0
            collection.arrays[set] = value == 0 ? [] : [value]
            cpu.x[0] = set
        case ("UIWindowScene","windows"), ("UIApplication","windows"):
            let windows = try make("NSArray")
            var refs = attributes.compactMap { key,fields in
                fields["windowScene"] == connectedScene && connectedScene != 0 ? key : nil
            }.sorted()
            for window in shownGuestWindows where !refs.contains(window) { refs.append(window) }
            if kind == "UIWindowScene" && object != connectedScene { refs = [] }
            try charge(refs.count)
            collection.arrays[windows] = refs
            cpu.x[0] = windows
        case ("UIWindowScene","statusBarManager"):
            if let manager = attributes[object]?["statusBarManager"] { cpu.x[0] = manager }
            else {
                let manager = try make("UIStatusBarManager")
                attributes[object,default:[:]]["statusBarManager"] = manager
                attributes[manager] = ["windowScene":object]
                cpu.x[0] = manager
            }
        case ("UIStatusBarManager","windowScene"): cpu.x[0] = attributes[object]?["windowScene"] ?? 0
        case ("UIStatusBarManager","isStatusBarHidden"), ("UIApplication","isStatusBarHidden"): cpu.x[0] = 1
        case ("UIStatusBarManager","statusBarStyle"), ("UIApplication","statusBarStyle"): cpu.x[0] = 0
        case ("UIStatusBarManager","statusBarFrame"), ("UIApplication","statusBarFrame"):
            for i in 0..<4 { cpu.fp[i] = 0 }
        case ("UIWindow","isKeyWindow"): cpu.x[0] = object == guestKeyWindow ? 1 : 0
        case ("UIWindow","screen"), ("UIWindowScene","screen"):
            if collection.screen == 0 { collection.screen = try make("UIScreen") }
            cpu.x[0] = collection.screen
        case ("UIWindow","setWindowLevel:"):
            guard Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0])).isFinite else { throw Stop("ウィンドウレベルが不正です") }
            attributes[object,default:[:]]["windowLevel"] = cpu.fp[0]
            refreshGuestWindows()
        case ("UIWindow","windowLevel"): cpu.fp[0] = attributes[object]?["windowLevel"] ?? 0
        case ("UIWindow","safeAreaInsets"), ("UIView","safeAreaInsets"):
            // No status bar, home indicator, or cutout overlays the virtual
            // guest canvas. UIEdgeInsets is returned in d0 through d3.
            for i in 0..<4 { cpu.fp[i] = 0 }
        case ("UIWindowScene","keyWindow"): cpu.x[0] = object == connectedScene ? guestKeyWindow : 0
        case ("UIApplication","statusBarOrientation"), ("UIWindowScene","interfaceOrientation"):
            // The guest renders on a fixed 390 x 844 portrait canvas.
            cpu.x[0] = 1
        case ("UIApplication","scheduledLocalNotifications"), ("UIApplication","setScheduledLocalNotifications:"),
             ("UIApplication","scheduleLocalNotification:"), ("UIApplication","cancelLocalNotification:"),
             ("UIApplication","cancelAllLocalNotifications"):
            // Session-local pending requests only. Never schedule, deliver
            // or cancel notifications belonging to the hosting application.
            var requests = background.localNotifications
            switch selector {
            case "scheduledLocalNotifications":
                let snapshot = try make("NSArray")
                collection.arrays[snapshot] = requests
                cpu.x[0] = snapshot
                return true
            case "cancelAllLocalNotifications": requests.removeAll()
            case "cancelLocalNotification:": requests.removeAll { $0 == arg }
            case "scheduleLocalNotification:": requests.append(arg)
            default:
                if arg == 0 { requests.removeAll() }
                else if let items = collection.arrays[arg] { requests = items }
                else { throw Stop("ローカル通知の配列が不正です") }
            }
            guard requests.count <= 64, requests.allSatisfy({ type($0) == "UILocalNotification" }) else {
                throw Stop("ローカル通知の形式または件数が未対応です")
            }
            background.localNotifications = requests
            cpu.x[0] = 0
        case ("UIView","nextResponder"):
            if let owner = attributes[object]?["controllerResponder"], attributes[owner]?["view"] == object {
                cpu.x[0] = owner
            } else { cpu.x[0] = attributes[object]?["superview"] ?? 0 }
        case ("UIViewController","nextResponder"):
            // A responder query must never cause a view to load.
            if let view = attributes[object]?["view"], let parent = attributes[view]?["superview"] {
                cpu.x[0] = parent
            } else { cpu.x[0] = attributes[object]?["rootWindow"] ?? 0 }
        case ("UIWindow","nextResponder"): cpu.x[0] = application
        case ("UIResponder","nextResponder"), ("UIApplication","nextResponder"): cpu.x[0] = 0
        case ("UIApplication","keyWindow"): cpu.x[0] = guestKeyWindow
        case ("UIApplication","sharedApplication"): cpu.x[0] = application
        case ("UISceneSession","role"): cpu.x[0] = sceneRole
        case ("UISceneSession","scene"), ("UIWindowScene","session"): cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("UISceneConnectionOptions","URLContexts"), ("UISceneConnectionOptions","userActivities"):
            // The library launches from its own list, with no URL or activity.
            cpu.x[0] = try make("NSSet")
        case ("UISceneConnectionOptions","shortcutItem"), ("UISceneConnectionOptions","sourceApplication"),
             ("UISceneConnectionOptions","notificationResponse"), ("UISceneConnectionOptions","handoffUserActivityType"):
            cpu.x[0] = 0
        case ("NSSet","setByAddingObject:"), ("NSMutableSet","setByAddingObject:"),
             ("NSSet","setByAddingObjectsFromArray:"), ("NSMutableSet","setByAddingObjectsFromArray:"),
             ("NSSet","setByAddingObjectsFromSet:"), ("NSMutableSet","setByAddingObjectsFromSet:"):
            guard arg != 0 else { throw Stop("空の集合要素") }
            let lhs = try elements(object)
            let rhs = try selector == "setByAddingObject:" ? [arg] : elements(arg)
            guard lhs.count <= 4096, rhs.count <= 4096 else { throw Stop("集合演算の上限") }
            var seen = Set(try lhs.map(setKey))
            let added = try rhs.filter { try seen.insert(setKey($0)).inserted }
            try charge(lhs.count + added.count)
            let copy = try make("NSSet")
            collection.arrays[copy] = lhs + added
            cpu.x[0] = copy
        case ("NSSet","intersectsSet:"), ("NSMutableSet","intersectsSet:"),
             ("NSSet","isSubsetOfSet:"), ("NSMutableSet","isSubsetOfSet:"),
             ("NSSet","isEqualToSet:"), ("NSMutableSet","isEqualToSet:"),
             ("NSMutableSet","unionSet:"), ("NSMutableSet","minusSet:"),
             ("NSMutableSet","intersectSet:"), ("NSMutableSet","addObjectsFromArray:"),
             ("NSOrderedSet","intersectsOrderedSet:"), ("NSMutableOrderedSet","intersectsOrderedSet:"),
             ("NSOrderedSet","isSubsetOfOrderedSet:"), ("NSMutableOrderedSet","isSubsetOfOrderedSet:"),
             ("NSOrderedSet","isEqualToOrderedSet:"), ("NSMutableOrderedSet","isEqualToOrderedSet:"),
             ("NSMutableOrderedSet","unionOrderedSet:"), ("NSMutableOrderedSet","minusOrderedSet:"),
             ("NSMutableOrderedSet","intersectOrderedSet:"), ("NSMutableOrderedSet","addObjectsFromArray:"),
             ("NSMutableOrderedSet","unionSet:"), ("NSMutableOrderedSet","minusSet:"),
             ("NSMutableOrderedSet","intersectSet:"):
            let lhs = try elements(object), rhs = try elements(arg)
            guard lhs.count <= 4096 && rhs.count <= 4096 else { throw Stop("集合演算の上限") }
            var keys = Set(try lhs.map(setKey))
            let other = Set(try rhs.map(setKey))
            switch selector {
            case "intersectsSet:", "intersectsOrderedSet:": cpu.x[0] = keys.isDisjoint(with:other) ? 0 : 1
            case "isSubsetOfSet:", "isSubsetOfOrderedSet:": cpu.x[0] = keys.isSubset(of:other) ? 1 : 0
            case "isEqualToSet:": cpu.x[0] = keys == other ? 1 : 0
            case "isEqualToOrderedSet:":
                cpu.x[0] = try lhs.map(setKey) == rhs.map(setKey) ? 1 : 0
            case "minusSet:", "intersectSet:", "minusOrderedSet:", "intersectOrderedSet:":
                let keepMatches = selector.hasPrefix("intersect")
                collection.arrays[object] = try lhs.filter { try other.contains(setKey($0)) == keepMatches }
            default:
                let added = try rhs.filter { try keys.insert(setKey($0)).inserted }
                try charge(added.count)
                collection.arrays[object] = lhs + added
            }
        case ("NSCountedSet","setWithArray:"), ("NSCountedSet","initWithArray:"),
             ("NSCountedSet","setWithSet:"), ("NSCountedSet","initWithSet:"),
             ("NSCountedSet","initWithCapacity:"), ("NSCountedSet","setWithCapacity:"), ("NSCountedSet","set"):
            let dest = try selector.hasPrefix("init") ? object : make(kind)
            let values = try selector.hasSuffix("Array:") || selector.hasSuffix("Set:") ? elements(arg) : []
            try charge(values.count)
            var counts = [String:Int](), unique = [Int]()
            for value in values {
                let key = try setKey(value)
                if counts[key] == nil { unique.append(value) }
                counts[key,default:0] += 1
            }
            collection.multiplicity[dest] = counts
            collection.arrays[dest] = unique
            cpu.x[0] = dest
        case ("NSCountedSet","countForObject:"), ("NSCountedSet","addObject:"),
             ("NSCountedSet","removeObject:"), ("NSCountedSet","containsObject:"):
            let key = try setKey(arg)
            let count = collection.multiplicity[object]?[key] ?? 0
            switch selector {
            case "countForObject:": cpu.x[0] = count
            case "containsObject:": cpu.x[0] = count == 0 ? 0 : 1
            case "addObject:":
                guard arg != 0, count < Int.max else { throw Stop("集合の値が不正です") }
                if count == 0 {
                    try charge(1)
                    collection.arrays[object,default:[]].append(arg)
                }
                collection.multiplicity[object,default:[:]][key] = count+1
            default:
                if count == 1 {
                    let values = collection.arrays[object] ?? []
                    collection.arrays[object] = try values.filter { try setKey($0) != key }
                    collection.multiplicity[object]?[key] = nil
                } else if count > 1 { collection.multiplicity[object]?[key] = count-1 }
            }
        case ("NSCountedSet","removeAllObjects"):
            collection.multiplicity[object] = [:]
            collection.arrays[object] = []
        case ("NSCountedSet","copy"), ("NSCountedSet","copyWithZone:"), ("NSCountedSet","mutableCopy"):
            let dest = try make(kind)
            collection.multiplicity[dest] = collection.multiplicity[object]
            collection.arrays[dest] = collection.arrays[object]
            cpu.x[0] = dest
        case ("NSCountedSet","count"), ("NSCountedSet","allObjects"), ("NSCountedSet","objectEnumerator"),
             ("NSCountedSet","anyObject"), ("NSCountedSet","countByEnumeratingWithState:objects:count:"):
            return try foundation(selector,object,"NSSet",arg)
        case ("NSSet","setWithSet:"), ("NSMutableSet","setWithSet:"),
             ("NSSet","initWithSet:"), ("NSMutableSet","initWithSet:"),
             ("NSSet","setWithArray:"), ("NSMutableSet","setWithArray:"),
             ("NSSet","initWithArray:"), ("NSMutableSet","initWithArray:"):
            let target = try selector.hasPrefix("init") ? object : make(kind)
            let items = try elements(arg)
            try charge(items.count)
            var seen = Set<String>()
            collection.arrays[target] = try items.filter { item in
                try seen.insert(setKey(item)).inserted
            }
            cpu.x[0] = target
        case ("NSSet","initWithObjects:"), ("NSSet","setWithObjects:"),
             ("NSMutableArray","initWithObjects:"), ("NSMutableArray","arrayWithObjects:"),
             ("NSArray","initWithObjects:"), ("NSArray","arrayWithObjects:"):
            var refs = [Int](), seen = Set<Int>()
            var index = 0, item = arg
            while item != 0 {
                try charge(1)
                if kind != "NSSet" || seen.insert(item).inserted { refs.append(item) }
                item = try cpu.read(cpu.x[31] &+ (8*index),8)
                index += 1
            }
            let id = try selector == "initWithObjects:" ? object : make(kind)
            collection.arrays[id] = refs
            cpu.x[0] = id
        case ("NSOrderedSet","orderedSetWithOrderedSet:range:copyItems:"),
             ("NSMutableOrderedSet","orderedSetWithOrderedSet:range:copyItems:"),
             ("NSOrderedSet","initWithOrderedSet:range:copyItems:"),
             ("NSMutableOrderedSet","initWithOrderedSet:range:copyItems:"):
            let values = try elements(arg), length = cpu.x[4], shouldCopy = cpu.x[5] & 1 != 0
            guard (0...values.count).contains(second), (0...values.count-second).contains(length) else {
                throw Stop("順序付き集合の範囲外")
            }
            try charge(length)
            var items = [Int]()
            for value in values[second..<(second+length)] {
                if !shouldCopy { items.append(value); continue }
                let saved = cpu.x
                defer { cpu.x = saved }
                cpu.x[2] = 0
                if try foundation("copyWithZone:",value,type(value),0) {
                    items.append(cpu.x[0])
                } else if let cls = classIDs[type(value)], let imp = try inheritedMethod(cls,"copyWithZone:",isClass:false) {
                    let copy = try runBlockHelper(imp,value,registerSelector("copyWithZone:"),0)
                    guard copy != 0 else { throw Stop("要素のコピー失敗") }
                    items.append(copy)
                } else { throw Stop("コピーできない要素 " + type(value)) }
            }
            let id = try selector.hasPrefix("init") ? object : make(kind)
            collection.arrays[id] = items
            cpu.x[0] = id
        case ("NSOrderedSet","orderedSetWithArray:"), ("NSMutableOrderedSet","orderedSetWithArray:"),
             ("NSOrderedSet","initWithArray:"), ("NSMutableOrderedSet","initWithArray:"),
             ("NSOrderedSet","orderedSetWithOrderedSet:"), ("NSMutableOrderedSet","orderedSetWithOrderedSet:"),
             ("NSOrderedSet","initWithOrderedSet:"), ("NSMutableOrderedSet","initWithOrderedSet:"):
            let items = try elements(arg)
            try charge(items.count)
            var keys = Set<String>()
            let unique = try items.filter { item in
                if type(item) == "NSString" { return keys.insert("s"+(try text(item))).inserted }
                if let n = try numberValue(item) { return keys.insert("n"+String(n)).inserted }
                return keys.insert("p"+String(item)).inserted
            }
            let id = try selector.hasPrefix("init") ? object : make(kind)
            collection.arrays[id] = unique
            cpu.x[0] = id
        case ("NSOrderedSet","set"), ("NSMutableOrderedSet","set"):
            let set = try make("NSSet")
            collection.arrays[set] = collection.arrays[object] ?? []
            cpu.x[0] = set
        case ("NSOrderedSet","orderedSetWithObject:"), ("NSMutableOrderedSet","orderedSetWithObject:"),
             ("NSMutableArray","arrayWithObject:"), ("NSMutableSet","setWithObject:"), ("NSSet","setWithObject:"), ("NSArray","arrayWithObject:"):
            guard arg != 0 else { throw Stop("空のコレクション要素") }
            try charge(1)
            let id = try make(kind)
            collection.arrays[id] = [collectionElement(arg)]
            cpu.x[0] = id
        case ("NSMutableOrderedSet","orderedSet"), ("NSOrderedSet","orderedSet"),
             ("NSMutableOrderedSet","orderedSetWithCapacity:"):
            cpu.x[0] = try make(kind)
            collection.arrays[cpu.x[0]] = []
        case ("NSHashTable","count"), ("NSMutableOrderedSet","count"), ("NSOrderedSet","count"):
            cpu.x[0] = collection.arrays[object]?.count ?? 0
        case ("NSMutableOrderedSet","objectAtIndex:"), ("NSOrderedSet","objectAtIndex:"),
             ("NSMutableOrderedSet","objectAtIndexedSubscript:"), ("NSOrderedSet","objectAtIndexedSubscript:"):
            guard let items = collection.arrays[object], items.indices.contains(arg) else { throw Stop("コレクションの範囲外") }
            cpu.x[0] = items[arg]
        case ("NSHashTable","copy"), ("NSHashTable","copyWithZone:"), ("NSMapTable","copy"), ("NSMapTable","copyWithZone:"):
            let copy = try make(kind)
            collection.arrays[copy] = collection.arrays[object]
            collection.dictionaries[copy] = collection.dictionaries[object]
            attributes[copy] = attributes[object]
            cpu.x[0] = copy
        case ("NSHashTable","weakObjectsHashTable"), ("NSHashTable","hashTableWithOptions:"),
             ("NSMutableSet","setWithCapacity:"), ("NSMutableSet","set"), ("NSSet","set"): cpu.x[0] = try make(kind)
        case ("NSArray","indexOfObjectIdenticalTo:"), ("NSMutableArray","indexOfObjectIdenticalTo:"),
             ("NSArray","indexOfObjectIdenticalTo:inRange:"), ("NSMutableArray","indexOfObjectIdenticalTo:inRange:"):
            let values = try elements(object)
            let ranged = selector.hasSuffix("inRange:")
            let start = ranged ? second : 0, length = ranged ? cpu.x[4] : values.count
            guard start >= 0, start <= values.count, length >= 0, length <= values.count-start else {
                throw Stop("配列の検索範囲外")
            }
            // ArraySlice indices stay relative to the original NSArray.
            cpu.x[0] = values[start..<(start+length)].firstIndex(of:arg) ?? NSNotFound
        case ("NSArray","containsObject:"), ("NSMutableArray","containsObject:"),
             ("NSArray","indexOfObject:"), ("NSMutableArray","indexOfObject:"),
             ("NSHashTable","addObject:"), ("NSHashTable","removeObject:"), ("NSHashTable","containsObject:"),
             ("NSMutableOrderedSet","addObject:"), ("NSMutableOrderedSet","removeObject:"),
             ("NSOrderedSet","indexOfObject:"), ("NSMutableOrderedSet","indexOfObject:"),
             ("NSMutableOrderedSet","containsObject:"), ("NSOrderedSet","containsObject:"),
             ("NSMutableSet","addObject:"), ("NSMutableSet","removeObject:"),
             ("NSMutableSet","containsObject:"), ("NSSet","containsObject:"):
            let index = try collection.arrays[object,default:[]].firstIndex { value in
                if value == arg { return true }
                if classReference(value) || classReference(arg) { return false }
                if type(value) == "NSString", type(arg) == "NSString" { return try text(value) == text(arg) }
                if let number = try numberValue(value) { return try number == numberValue(arg) }
                return false
            }
            if selector == "indexOfObject:" { cpu.x[0] = index ?? NSNotFound }
            else if selector == "addObject:", index == nil {
                try charge(1)
                collection.arrays[object,default:[]].append(collectionElement(arg))
            } else if selector == "removeObject:", let index {
                collection.arrays[object]?.remove(at:index)
            } else if selector == "containsObject:" { cpu.x[0] = index == nil ? 0 : 1 }
        case ("NSHashTable","allObjects"), ("NSMutableOrderedSet","array"), ("NSOrderedSet","array"),
             ("NSMutableSet","allObjects"), ("NSSet","allObjects"):
            cpu.x[0] = try make("NSArray")
            collection.arrays[cpu.x[0]] = collection.arrays[object]
        case ("NSCharacterSet","characterSetWithCharactersInString:"), ("NSMutableCharacterSet","characterSetWithCharactersInString:"):
            let id = try make(kind)
            // The Windows Foundation string initializer can discard non-BMP
            // characters. Construct from scalar values on every platform.
            var set = CharacterSet()
            for scalar in try text(arg).unicodeScalars { set.insert(scalar) }
            collection.characterSets[id] = set
            cpu.x[0] = id
        case ("NSString","stringByRemovingPercentEncoding"), ("NSString","stringByReplacingPercentEscapesUsingEncoding:"):
            guard selector == "stringByRemovingPercentEncoding" || arg == 4 else {
                throw Stop("パーセントエンコードは UTF-8 のみ対応しています")
            }
            cpu.x[0] = try property(text(object).removingPercentEncoding)
        case ("NSString","stringByAddingPercentEncodingWithAllowedCharacters:"):
            guard let set = collection.characterSets[arg] else { throw Stop("文字集合がありません") }
            cpu.x[0] = try property(text(object).addingPercentEncoding(withAllowedCharacters:set))
        case ("NSMutableCharacterSet","alphanumericCharacterSet"), ("NSCharacterSet","alphanumericCharacterSet"):
            let id = try make(kind)
            collection.characterSets[id] = .alphanumerics
            cpu.x[0] = id
        case ("NSMutableCharacterSet","addCharactersInRange:"), ("NSMutableCharacterSet","removeCharactersInRange:"),
             ("NSCharacterSet","characterSetWithRange:"), ("NSMutableCharacterSet","characterSetWithRange:"):
            guard (0...0x110000).contains(arg), second >= 0, second <= 0x110000-arg else {
                throw Stop("文字集合の Unicode 範囲が不正です")
            }
            let creating = selector == "characterSetWithRange:"
            let target = try creating ? make(kind) : object
            var set = collection.characterSets[target] ?? CharacterSet()
            // NSRange here addresses Unicode values, not UTF-16 positions.
            // Split at the surrogate gap so both bounds are valid scalars.
            for plane in [0..<0xd800,0xe000..<0x110000] {
                let lo = max(arg,plane.lowerBound), hi = min(arg+second,plane.upperBound)
                guard lo < hi, let a = Unicode.Scalar(lo), let b = Unicode.Scalar(hi-1) else { continue }
                if selector == "removeCharactersInRange:" { set.remove(charactersIn:a...b) }
                else { set.insert(charactersIn:a...b) }
            }
            collection.characterSets[target] = set
            cpu.x[0] = creating ? target : 0
        case ("NSMutableCharacterSet","invert"):
            collection.characterSets[object,default:CharacterSet()].invert()
            cpu.x[0] = 0
        case ("NSCharacterSet","mutableCopy"), ("NSMutableCharacterSet","mutableCopy"),
             ("NSCharacterSet","mutableCopyWithZone:"), ("NSMutableCharacterSet","mutableCopyWithZone:"),
             ("NSCharacterSet","copyWithZone:"), ("NSMutableCharacterSet","copyWithZone:"),
             ("NSCharacterSet","copy"), ("NSMutableCharacterSet","copy"):
            let id = try make(selector.hasPrefix("copy") ? "NSCharacterSet" : "NSMutableCharacterSet")
            collection.characterSets[id] = collection.characterSets[object] ?? CharacterSet()
            cpu.x[0] = id
        case ("NSMutableCharacterSet","removeCharactersInString:"), ("NSMutableCharacterSet","addCharactersInString:"):
            var set = collection.characterSets[object] ?? CharacterSet()
            let adding = selector == "addCharactersInString:"
            for scalar in try text(arg).unicodeScalars {
                if adding { set.insert(scalar) } else { set.remove(scalar) }
            }
            collection.characterSets[object] = set
            cpu.x[0] = 0
        case ("NSCharacterSet","invertedSet"), ("NSMutableCharacterSet","invertedSet"):
            let id = try make("NSCharacterSet")
            collection.characterSets[id] = collection.characterSets[object,default:CharacterSet()].inverted
            cpu.x[0] = id
        case ("NSString","rangeOfCharacterFromSet:"), ("NSString","rangeOfCharacterFromSet:options:"),
             ("NSString","rangeOfCharacterFromSet:options:range:"):
            guard let set = collection.characterSets[arg] else { throw Stop("文字集合がありません") }
            let string = try text(object) as NSString
            let flags = selector == "rangeOfCharacterFromSet:" ? 0 : second
            let options = NSString.CompareOptions(rawValue:UInt(bitPattern:flags))
            let start = selector.hasSuffix("range:") ? cpu.x[4] : 0
            let length = selector.hasSuffix("range:") ? cpu.x[5] : string.length
            guard start >= 0, start <= string.length, length >= 0, length <= string.length-start else {
                throw Stop("文字集合の検索範囲が不正です")
            }
            let range = string.rangeOfCharacter(from:set,options:options,range:NSRange(location:start,length:length))
            cpu.x[0] = range.location
            cpu.x[1] = range.length
        case ("NSString","stringByTrimmingCharactersInSet:"):
            guard let set = collection.characterSets[arg] else { throw Stop("文字集合がありません") }
            let id = try make(kind)
            stringValues[id] = try text(object).trimmingCharacters(in:set)
            cpu.x[0] = id
        case ("NSTimeZone","defaultTimeZone"), ("NSTimeZone","systemTimeZone"), ("NSTimeZone","localTimeZone"),
             ("NSTimeZone","timeZoneWithName:"), ("NSTimeZone","timeZoneWithAbbreviation:"),
             ("NSTimeZone","timeZoneForSecondsFromGMT:"):
            let zone:TimeZone?
            switch selector {
            case "timeZoneWithName:": zone = try TimeZone(identifier:text(arg))
            case "timeZoneWithAbbreviation:":
                let abbreviation = try text(arg)
                zone = abbreviation.utf8.count <= 64 ? TimeZone(abbreviation:abbreviation) : nil
            case "timeZoneForSecondsFromGMT:": zone = TimeZone(secondsFromGMT:arg)
            case "localTimeZone": zone = .autoupdatingCurrent
            default: zone = .current
            }
            guard let zone else { cpu.x[0] = 0; return true }
            let ref = try make(kind)
            collection.timeZones[ref] = zone
            cpu.x[0] = ref
        case ("NSTimeZone","name"), ("NSTimeZone","abbreviation"), ("NSTimeZone","abbreviationForDate:"),
             ("NSTimeZone","secondsFromGMT"), ("NSTimeZone","secondsFromGMTForDate:"),
             ("NSTimeZone","daylightSavingTimeOffset"), ("NSTimeZone","daylightSavingTimeOffsetForDate:"),
             ("NSTimeZone","nextDaylightSavingTimeTransition"), ("NSTimeZone","nextDaylightSavingTimeTransitionAfterDate:"),
             ("NSTimeZone","isDaylightSavingTime"), ("NSTimeZone","isDaylightSavingTimeForDate:"):
            guard let zone = collection.timeZones[object] else { throw Stop("未設定の時間帯") }
            var date = Date()
            if selector.hasSuffix("ForDate:") || selector.hasSuffix("AfterDate:") {
                if let interval = collection.dates[arg], interval.isFinite {
                    date = Date(timeIntervalSinceReferenceDate:interval)
                } else {
                    // A zone without a future transition can feed nil back
                    // into an offset query. Its current offset still applies.
                    guard arg == 0, selector.hasSuffix("ForDate:"),
                          zone.nextDaylightSavingTimeTransition(after:date) == nil else {
                        throw Stop("日付がありません")
                    }
                }
            }
            switch selector {
            case "name": cpu.x[0] = try property(zone.identifier)
            case "abbreviation","abbreviationForDate:": cpu.x[0] = try property(zone.abbreviation(for:date))
            case "secondsFromGMT","secondsFromGMTForDate:": cpu.x[0] = zone.secondsFromGMT(for:date)
            case "daylightSavingTimeOffset","daylightSavingTimeOffsetForDate:":
                cpu.fp[0] = Int(bitPattern:UInt(zone.daylightSavingTimeOffset(for:date).bitPattern))
                cpu.fpHigh[0] = 0
            case "nextDaylightSavingTimeTransition","nextDaylightSavingTimeTransitionAfterDate:":
                if let next = zone.nextDaylightSavingTimeTransition(after:date) { cpu.x[0] = try property(next) }
                else { cpu.x[0] = 0 }
            default: cpu.x[0] = zone.isDaylightSavingTime(for:date) ? 1 : 0
            }
        case ("NSDateFormatter","setDateFormat:"), ("NSDateFormatter","setTimeZone:"),
             ("NSDateFormatter","setLocale:"), ("NSDateFormatter","setLenient:"):
            var value = arg
            if selector == "setDateFormat:", arg != 0 {
                let pattern = try text(arg)
                guard pattern.utf8.count <= 256 else { throw Stop("日付書式の上限") }
                value = try property(pattern)
            } else if selector == "setTimeZone:", arg != 0, collection.timeZones[arg] == nil {
                throw Stop("不明な時間帯")
            } else if selector == "setLocale:", arg != 0, type(arg) != "NSLocale" {
                throw Stop("不明なロケール")
            }
            attributes[object,default:[:]][selector] = value == 0 ? nil : value
        case ("NSDateFormatter","setDateStyle:"), ("NSDateFormatter","setTimeStyle:"):
            guard (0...4).contains(arg) else { throw Stop("日付スタイルが不正です") }
            attributes[object,default:[:]][selector] = arg
        case ("NSDateFormatter","dateStyle"): cpu.x[0] = attributes[object]?["setDateStyle:"] ?? 0
        case ("NSDateFormatter","timeStyle"): cpu.x[0] = attributes[object]?["setTimeStyle:"] ?? 0
        case ("NSDateFormatter","dateFormat"): cpu.x[0] = attributes[object]?["setDateFormat:"] ?? 0
        case ("NSDateFormatter","isLenient"): cpu.x[0] = attributes[object]?["setLenient:"] ?? 0
        case ("NSDateFormatter","timeZone"), ("NSDateFormatter","locale"):
            let zone = selector == "timeZone"
            if let ref = attributes[object]?[zone ? "setTimeZone:" : "setLocale:"] { cpu.x[0] = ref }
            else { _ = try foundation(zone ? "defaultTimeZone" : "currentLocale",0,zone ? "NSTimeZone" : "NSLocale",0) }
        case ("NSDateFormatter","copy"), ("NSDateFormatter","copyWithZone:"):
            let ref = try make(kind)
            attributes[ref] = attributes[object]
            cpu.x[0] = ref
        case ("NSDateFormatter","stringFromDate:"), ("NSDateFormatter","dateFromString:"):
            guard collection.formatOperations < 2048 else { throw Stop("日付変換の上限") }
            collection.formatOperations += 1
            let formatter = DateFormatter()
            if let locale = attributes[object]?["setLocale:"], let name = attributes[locale]?["localeIdentifier"] {
                let identifier = try text(name)
                guard identifier.utf8.count < 128 else { throw Stop("ロケール名の上限") }
                formatter.locale = Locale(identifier:identifier)
            }
            if let zone = attributes[object]?["setTimeZone:"] { formatter.timeZone = collection.timeZones[zone] }
            if let style = attributes[object]?["setDateStyle:"] {
                formatter.dateStyle = DateFormatter.Style(rawValue:UInt(style)) ?? .none
            }
            if let style = attributes[object]?["setTimeStyle:"] {
                formatter.timeStyle = DateFormatter.Style(rawValue:UInt(style)) ?? .none
            }
            if let pattern = attributes[object]?["setDateFormat:"] { formatter.dateFormat = try text(pattern) }
            formatter.isLenient = attributes[object]?["setLenient:"] == 1
            if selector == "stringFromDate:" {
                guard let seconds = collection.dates[arg], seconds.isFinite, abs(seconds) < 4e11 else {
                    throw Stop("変換できない日付")
                }
                let result = formatter.string(from:Date(timeIntervalSinceReferenceDate:seconds))
                guard result.utf8.count <= 4096 else { throw Stop("日付文字列の上限") }
                cpu.x[0] = try property(result)
            } else {
                let value = try text(arg)
                guard value.utf8.count <= 4096, let date = formatter.date(from:value) else {
                    cpu.x[0] = 0
                    return true
                }
                let ref = try make("NSDate")
                collection.dates[ref] = date.timeIntervalSinceReferenceDate
                cpu.x[0] = ref
            }
        case ("NSDate","dateByAddingTimeInterval:"), ("NSDate","dateWithTimeInterval:sinceDate:"),
             ("NSDate","initWithTimeInterval:sinceDate:"):
            let source = selector == "dateByAddingTimeInterval:" ? object : arg
            let interval = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard let previous = collection.dates[source], (previous+interval).isFinite else {
                throw Stop("日付または時間間隔が不正です")
            }
            let result = try selector.hasPrefix("init") ? object : make("NSDate")
            collection.dates[result] = previous + interval
            cpu.x[0] = result
        case ("NSDate","earlierDate:"), ("NSDate","laterDate:"), ("NSDate","compare:"),
             ("NSDate","isEqualToDate:"):
            guard let first = collection.dates[object], let second = collection.dates[arg] else {
                if selector == "isEqualToDate:" { cpu.x[0] = 0; break }
                throw Stop("比較する日付がありません")
            }
            switch selector {
            case "earlierDate:": cpu.x[0] = first <= second ? object : arg
            case "laterDate:": cpu.x[0] = first >= second ? object : arg
            case "compare:": cpu.x[0] = first < second ? -1 : first > second ? 1 : 0
            default: cpu.x[0] = first == second ? 1 : 0
            }
        case ("NSDate","copy"), ("NSDate","copyWithZone:"):
            cpu.x[0] = object
        case ("NSDate","distantPast"), ("NSDate","distantFuture"):
            let date = try make(kind)
            collection.dates[date] = (selector == "distantPast" ? Date.distantPast : Date.distantFuture).timeIntervalSinceReferenceDate
            cpu.x[0] = date
        case ("NSDate","date"), ("NSDate","now"), ("NSDate","dateWithTimeIntervalSince1970:"),
             ("NSDate","dateWithTimeIntervalSinceReferenceDate:"), ("NSDate","dateWithTimeIntervalSinceNow:"):
            let time = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            let date = try make(kind)
            let now = Date().timeIntervalSinceReferenceDate
            switch selector {
            case "date","now": collection.dates[date] = now
            case "dateWithTimeIntervalSince1970:": collection.dates[date] = time-Date.timeIntervalBetween1970AndReferenceDate
            case "dateWithTimeIntervalSinceNow:": collection.dates[date] = now+time
            default: collection.dates[date] = time
            }
            cpu.x[0] = date
        case ("NSDate","timeIntervalSinceReferenceDate"), ("NSDate","timeIntervalSince1970"),
             ("NSDate","timeIntervalSinceDate:"), ("NSDate","timeIntervalSinceNow"):
            var time = collection.dates[object] ?? Date().timeIntervalSinceReferenceDate
            if selector == "timeIntervalSince1970" { time += Date.timeIntervalBetween1970AndReferenceDate }
            if selector == "timeIntervalSinceNow" { time -= Date().timeIntervalSinceReferenceDate }
            if selector == "timeIntervalSinceDate:" {
                guard let other = collection.dates[arg] else { throw Stop("日付がありません") }
                time -= other
            }
            cpu.fp[0] = Int(truncatingIfNeeded:time.bitPattern)
        case ("NSThread","currentThread"), ("NSThread","mainThread"):
            let main = selector == "mainThread" ? 1 : localThreadID
            if threads[main] == nil { threads[main] = try make(kind) }
            cpu.x[0] = threads[main] ?? 0
        case ("NSThread","isMainThread"):
            cpu.x[0] = (threads[1] == object || (objects[object] == nil && !inBackgroundBlock)) ? 1 : 0
        case ("NSThread","name"): cpu.x[0] = attributes[object]?["name"] ?? 0
        case ("NSThread","setName:"): attributes[object,default:[:]]["name"] = arg
        case ("NSThread","threadDictionary"):
            if attributes[object]?["threadDictionary"] == nil {
                attributes[object,default:[:]]["threadDictionary"] = try make("NSMutableDictionary")
            }
            cpu.x[0] = attributes[object]?["threadDictionary"] ?? 0
        case ("NSUUID","UUID"), ("NSUUID","init"), ("NSUUID","initWithUUIDString:"):
            let value = try selector == "initWithUUIDString:" ? UUID(uuidString:text(arg)) : UUID()
            guard let value else { cpu.x[0] = 0; return true }
            let uuid = try selector == "UUID" ? make(kind) : object
            collection.uuids[uuid] = value
            cpu.x[0] = uuid
        case ("NSUUID","UUIDString"), ("NSUUID","description"):
            cpu.x[0] = try property(collection.uuids[object]?.uuidString)
        case ("NSUUID","copyWithZone:"), ("NSUUID","copy"): cpu.x[0] = object
        case ("NSUUID","getUUIDBytes:"):
            guard var bytes = collection.uuids[object]?.uuid else { throw Stop("未初期化の UUID") }
            try withUnsafeBytes(of:&bytes) { buffer in
                for (i,b) in buffer.enumerated() { try cpu.write(arg &+ i,Int(b),1) }
            }
        case ("NSOperationQueue","mainQueue"), ("NSOperationQueue","currentQueue"):
            if mainOperationQueue == 0 { mainOperationQueue = try make(kind) }
            if selector == "currentQueue" && type(currentQueue) == kind { cpu.x[0] = currentQueue }
            else { cpu.x[0] = selector == "mainQueue" || !inBackgroundBlock ? mainOperationQueue : 0 }
        case ("NSOperationQueue","setUnderlyingQueue:"): try configureOperationTarget(object,arg)
        case ("NSOperationQueue","underlyingQueue"): cpu.x[0] = attributes[object]?["target"] ?? 0
        case ("NSOperationQueue","setName:"):
            queues[object] = try arg == 0 ? nil : text(arg)
            attributes[object,default:[:]]["name"] = arg
        case ("NSOperationQueue","name"): cpu.x[0] = attributes[object]?["name"] ?? 0
        case ("NSOperationQueue","setMaxConcurrentOperationCount:"):
            guard arg > 0 || arg == -1 else { throw Stop("未対応のキュー並列度") }
            attributes[object,default:[:]]["limit"] = arg
        case ("NSOperationQueue","maxConcurrentOperationCount"):
            cpu.x[0] = attributes[object]?["limit"] ?? (object == mainOperationQueue ? 1 : -1)
        case ("NSOperationQueue","setQualityOfService:"):
            attributes[object,default:[:]]["qos"] = arg
        case ("NSOperationQueue","qualityOfService"): cpu.x[0] = attributes[object]?["qos"] ?? 17
        case ("NSOperationQueue","operationCount"): cpu.x[0] = operationCount(object)
        case ("NSBlockOperation","blockOperationWithBlock:"):
            let operation = try make(kind)
            let (entry,copy) = try copyGuestBlock(arg)
            attributes[operation] = ["executionBlock":copy,"entry":entry]
            cpu.x[0] = operation
        case ("NSBlockOperation","setQueuePriority:"):
            attributes[object,default:[:]]["priority"] = arg >= 8 ? 8 : arg >= 4 ? 4 : arg <= -8 ? -8 : arg <= -4 ? -4 : 0
        case ("NSBlockOperation","queuePriority"): cpu.x[0] = attributes[object]?["priority"] ?? 0
        case ("NSBlockOperation","cancel"): attributes[object,default:[:]]["cancelled"] = 1
        case ("NSBlockOperation","isCancelled"): cpu.x[0] = attributes[object]?["cancelled"] ?? 0
        case ("NSBlockOperation","isExecuting"): cpu.x[0] = attributes[object]?["executing"] ?? 0
        case ("NSBlockOperation","isFinished"): cpu.x[0] = attributes[object]?["finished"] ?? 0
        case ("NSOperationQueue","setSuspended:"): attributes[object,default:[:]]["suspended"] = arg & 1
        case ("NSOperationQueue","isSuspended"): cpu.x[0] = attributes[object]?["suspended"] ?? 0
        case ("NSOperationQueue","addOperation:"): try submitBlockOperation(arg,to:object)
        case ("NSOperationQueue","addOperationWithBlock:"): try enqueueOperation(arg,queue:object)
        // The guest viewport is 390 by 844 points at a fixed 3x scale.
        case ("UIView","setOverrideUserInterfaceStyle:"), ("UIWindow","setOverrideUserInterfaceStyle:"),
             ("UIViewController","setOverrideUserInterfaceStyle:"):
            guard (0...2).contains(arg) else { throw Stop("未対応の表示スタイル") }
            attributes[object,default:[:]]["overrideUserInterfaceStyle"] = arg
            cpu.x[0] = 0
        case ("UIView","overrideUserInterfaceStyle"), ("UIWindow","overrideUserInterfaceStyle"),
             ("UIViewController","overrideUserInterfaceStyle"):
            cpu.x[0] = attributes[object]?["overrideUserInterfaceStyle"] ?? 0
        case ("UITraitCollection","performAsCurrentTraitCollection:"):
            // This is a synchronous, nonescaping block. Scope the override
            // to its guest thread and unwind it on nested calls and errors.
            guard arg != 0, type(object) == "UITraitCollection" else { throw Stop("表示特性のブロックがありません") }
            let entry = try cpu.read(arg &+ 16,8)
            let thread = localThreadID, saved = collection.scopedTraits[localThreadID]
            collection.scopedTraits[thread] = object
            defer { collection.scopedTraits[thread] = saved }
            try runBlockHelper(entry,arg,0)
            cpu.x[0] = 0
        case ("UIScreen","traitCollection"), ("UIWindowScene","traitCollection"),
             ("UIViewController","traitCollection"), ("UIView","traitCollection"),
             ("UIWindow","traitCollection"), ("UITraitCollection","currentTraitCollection"):
            if selector == "currentTraitCollection", let scoped = collection.scopedTraits[localThreadID] {
                cpu.x[0] = scoped
                return true
            }
            var target = object, style = 0
            for _ in 0..<64 {
                guard target != 0 else { break }
                style = attributes[target]?["overrideUserInterfaceStyle"] ?? 0
                if style != 0 { break }
                target = attributes[target]?["superview"] ?? navigation.containers[target] ?? navigation.parents[target] ?? 0
            }
            if style == 2 {
                if collection.darkTraits == 0 {
                    collection.darkTraits = try make("UITraitCollection")
                    attributes[collection.darkTraits] = ["userInterfaceStyle":2]
                }
                cpu.x[0] = collection.darkTraits
            } else {
                if collection.traits == 0 { collection.traits = try make("UITraitCollection") }
                cpu.x[0] = collection.traits
            }
        case ("UITraitCollection","traitCollectionWithHorizontalSizeClass:"),
             ("UITraitCollection","traitCollectionWithVerticalSizeClass:"),
             ("UITraitCollection","traitCollectionWithUserInterfaceStyle:"),
             ("UITraitCollection","traitCollectionWithUserInterfaceIdiom:"),
             ("UITraitCollection","traitCollectionWithForceTouchCapability:"),
             ("UITraitCollection","traitCollectionWithLegibilityWeight:"),
             ("UITraitCollection","traitCollectionWithUserInterfaceLevel:"),
             ("UITraitCollection","traitCollectionWithDisplayGamut:"),
             ("UITraitCollection","traitCollectionWithDisplayScale:"),
             ("UITraitCollection","traitCollectionWithLayoutDirection:"),
             ("UITraitCollection","traitCollectionWithAccessibilityContrast:"),
             ("UITraitCollection","traitCollectionWithPreferredContentSizeCategory:"):
            let suffix = selector.dropFirst("traitCollectionWith".count).dropLast()
            let field = suffix.prefix(1).lowercased() + suffix.dropFirst()
            var value = arg
            switch field {
            case "displayScale":
                let scale = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
                guard scale >= 0, scale.isFinite else { throw Stop("不正な表示倍率") }
                value = cpu.fp[0]
            case "preferredContentSizeCategory":
                guard arg != 0 else { throw Stop("文字サイズ設定が空です") }
            case "userInterfaceIdiom":
                guard (-1...6).contains(arg) else { throw Stop("不正な端末種別") }
            case "legibilityWeight","userInterfaceLevel","layoutDirection","accessibilityContrast":
                guard (-1...1).contains(arg) else { throw Stop("不正な表示特性") }
            case "displayGamut":
                guard (-1...2).contains(arg) else { throw Stop("不正な表示特性") }
            default:
                guard (0...2).contains(arg) else { throw Stop("不正な表示特性") }
            }
            let traits = try make("UITraitCollection")
            attributes[traits] = ["partialTraits":1,field:value]
            cpu.x[0] = traits
        case ("UITraitCollection","traitCollectionWithTraitsFromCollections:"):
            guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(arg)) else {
                throw Stop("表示特性の配列が必要です")
            }
            let sources = try elements(arg)
            guard sources.count <= 256 else { throw Stop("表示特性の結合上限") }
            var combined = ["partialTraits":1]
            for source in sources {
                guard type(source) == "UITraitCollection" else { throw Stop("表示特性以外は結合できません") }
                let fields = attributes[source] ?? [:]
                if fields["partialTraits"] == nil {
                    for (name,value) in Self.screenTraits { combined[name] = value }
                }
                for name in Self.screenTraits.keys where fields[name] != nil {
                    let undefined = Self.unspecifiedTraits[name] ?? 0
                    if fields[name] != undefined { combined[name] = fields[name] }
                }
                if let category = fields["preferredContentSizeCategory"] { combined["preferredContentSizeCategory"] = category }
            }
            let traits = try make("UITraitCollection")
            attributes[traits] = combined
            cpu.x[0] = traits
        case ("UITraitCollection","userInterfaceStyle"), ("UITraitCollection","userInterfaceIdiom"),
             ("UITraitCollection","horizontalSizeClass"), ("UITraitCollection","verticalSizeClass"),
             ("UITraitCollection","forceTouchCapability"), ("UITraitCollection","userInterfaceLevel"),
             ("UITraitCollection","legibilityWeight"),
             ("UITraitCollection","displayGamut"), ("UITraitCollection","displayScale"),
             ("UITraitCollection","layoutDirection"), ("UITraitCollection","accessibilityContrast"):
            let fields = attributes[object] ?? [:]
            let defaults = fields["partialTraits"] == nil ? Self.screenTraits : Self.unspecifiedTraits
            let value = fields[selector] ?? defaults[selector] ?? 0
            if selector == "displayScale" { cpu.fp[0] = value; cpu.fpHigh[0] = 0 }
            else { cpu.x[0] = value }
        case ("UIApplication","preferredContentSizeCategory"), ("UITraitCollection","preferredContentSizeCategory"):
            // The virtual display uses the default Dynamic Type size.
            if attributes[object]?["preferredContentSizeCategory"] == nil {
                let category = try property("UICTContentSizeCategoryL")
                attributes[object,default:[:]]["preferredContentSizeCategory"] = category
            }
            cpu.x[0] = attributes[object]?["preferredContentSizeCategory"] ?? 0
        case ("UIView","semanticContentAttribute"):
            cpu.x[0] = attributes[object]?["semanticContentAttribute"] ?? 0
        case ("UIView","setSemanticContentAttribute:"):
            guard (0...4).contains(arg) else { throw Stop("ビューの表示方向が不正です") }
            attributes[object,default:[:]]["semanticContentAttribute"] = arg
            attributes[object]?["layoutDirty"] = 1
            cpu.x[0] = 0
        case ("UIView","userInterfaceLayoutDirectionForSemanticContentAttribute:"),
             ("UIView","userInterfaceLayoutDirectionForSemanticContentAttribute:relativeToLayoutDirection:"):
            let parent = selector.hasSuffix("relativeToLayoutDirection:") ? second : 0
            guard (0...4).contains(arg), parent == 0 || parent == 1 else { throw Stop("ビューの表示方向が不正です") }
            cpu.x[0] = arg == 0 ? parent : (arg == 4 ? 1 : 0)
        case ("UIView","effectiveUserInterfaceLayoutDirection"), ("UIWindow","effectiveUserInterfaceLayoutDirection"):
            // Unspecified follows the nearest semantic ancestor. Playback,
            // spatial and forced LTR retain left-to-right ordering.
            var view = object, depth = 0
            while view != 0, (attributes[view]?["semanticContentAttribute"] ?? 0) == 0 {
                guard depth < 256 else { throw Stop("ビューの表示方向の階層上限") }
                view = attributes[view]?["superview"] ?? 0
                depth += 1
            }
            cpu.x[0] = attributes[view]?["semanticContentAttribute"] == 4 ? 1 : 0
        case ("UIApplication","userInterfaceLayoutDirection"): cpu.x[0] = 0
        case ("UIScreen","brightness"): cpu.fp[0] = Int(bitPattern:UInt(collection.brightness.bitPattern))
        case ("UIScreen","setBrightness:"):
            let value = Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            guard value.isFinite else { throw Stop("無効な画面輝度") }
            collection.brightness = min(1,max(0,value))
        case ("UIScreen","nativeBounds"):
            for (i,v) in [0.0,0.0,1170.0,2532.0].enumerated() { cpu.fp[i] = Int(bitPattern:UInt(v.bitPattern)) }
        case ("UIScreen","nativeScale"), ("UIScreen","scale"): cpu.fp[0] = Int(Double(3).bitPattern)
        case ("UIScreen","maximumFramesPerSecond"): cpu.x[0] = 60
        case ("UIDevice","currentDevice"):
            if collection.device == 0 { collection.device = try make(kind) }
            cpu.x[0] = collection.device
        case ("UIDevice","model"), ("UIDevice","localizedModel"), ("UIDevice","name"):
            cpu.x[0] = try property("iPad")
        case ("UIDevice","systemName"): cpu.x[0] = try property("iPadOS")
        case ("UIDevice","systemVersion"):
            cpu.x[0] = try property(guestSystemVersion)
        case ("UIDevice","userInterfaceIdiom"): cpu.x[0] = 1
        case ("UIDevice","identifierForVendor"), ("UIDevice","orientation"),
             ("UIDevice","batteryState"), ("UIDevice","proximityState"): cpu.x[0] = 0
        case ("UIDevice","setBatteryMonitoringEnabled:"):
            // Keep the guest's preference, with level and state still unknown.
            attributes[object,default:[:]]["batteryMonitoring"] = (arg & 255) == 0 ? 0 : 1
        case ("UIDevice","isBatteryMonitoringEnabled"), ("UIDevice","batteryMonitoringEnabled"):
            cpu.x[0] = attributes[object]?["batteryMonitoring"] ?? 0
        case ("UIDevice","batteryLevel"): cpu.fp[0] = Int(Float(-1).bitPattern)
        case ("UIDevice","beginGeneratingDeviceOrientationNotifications"):
            attributes[object,default:[:]]["orientationDepth",default:0] += 1
        case ("UIDevice","endGeneratingDeviceOrientationNotifications"):
            let depth = attributes[object]?["orientationDepth"] ?? 0
            attributes[object,default:[:]]["orientationDepth"] = max(0,depth-1)
        case ("UIDevice","isGeneratingDeviceOrientationNotifications"):
            cpu.x[0] = (attributes[object]?["orientationDepth"] ?? 0) > 0 ? 1 : 0
        // The guest network exposes no SIM, subscriber or cellular radio.
        // Keep references within this VM; no calls into host CoreTelephony.
        case ("CTTelephonyNetworkInfo","setDelegate:"):
            attributes[object,default:[:]]["delegate"] = arg == 0 ? nil : arg
            cpu.x[0] = 0
        case ("CTTelephonyNetworkInfo","delegate"):
            cpu.x[0] = attributes[object]?["delegate"] ?? 0
        case ("CTTelephonyNetworkInfo","subscriberCellularProvider"),
             ("CTTelephonyNetworkInfo","serviceSubscriberCellularProviders"),
             ("CTTelephonyNetworkInfo","currentRadioAccessTechnology"),
             ("CTTelephonyNetworkInfo","serviceCurrentRadioAccessTechnology"),
             ("CTTelephonyNetworkInfo","dataServiceIdentifier"):
            cpu.x[0] = 0
        case ("NSProcessInfo","processInfo"):
            if processInfo == 0 { processInfo = try make(kind) }
            cpu.x[0] = processInfo
        // A virtual single-core device without power or thermal throttling.
        case ("NSProcessInfo","thermalState"), ("NSProcessInfo","isLowPowerModeEnabled"): cpu.x[0] = 0
        case ("NSProcessInfo","processIdentifier"): try dispatch("_getpid")
        case ("NSProcessInfo","physicalMemory"): cpu.x[0] = cpu.heapLimit
        case ("NSProcessInfo","processorCount"), ("NSProcessInfo","activeProcessorCount"): cpu.x[0] = 1
        case ("NSProcessInfo","operatingSystemVersion"):
            let os = guestOSVersion
            // ARM64 indirect result for the three-word version structure.
            try cpu.write(cpu.x[8],os.majorVersion,8)
            try cpu.write(cpu.x[8] &+ 8,os.minorVersion,8)
            try cpu.write(cpu.x[8] &+ 16,os.patchVersion,8)
        case ("NSProcessInfo","environment"): cpu.x[0] = try make("NSDictionary")
        case ("NSProcessInfo","arguments"):
            let list = try make("NSArray")
            collection.arrays[list] = [try make("app")]
            cpu.x[0] = list
        case ("NSProcessInfo","processName"): cpu.x[0] = try make("app")
        case ("NSProcessInfo","systemUptime"):
            cpu.fp[0] = Int(truncatingIfNeeded:ProcessInfo.processInfo.systemUptime.bitPattern)
        case ("NSMethodSignature","signatureWithObjCTypes:"):
            if arg == 0 { cpu.x[0] = 0; return true }
            let types = try runtimeName(arg)
            guard !types.isEmpty else { throw Stop("空のメソッド型情報") }
            let signature = try make("NSMethodSignature")
            stringValues[signature] = types
            cpu.x[0] = signature
        case ("NSValue","valueWithCGSize:"), ("NSValue","valueWithCGPoint:"), ("NSValue","valueWithCGRect:"),
             ("NSValue","valueWithUIEdgeInsets:"), ("NSValue","valueWithCGVector:"),
             ("NSValue","CGSizeValue"), ("NSValue","CGPointValue"), ("NSValue","CGRectValue"),
             ("NSValue","UIEdgeInsetsValue"), ("NSValue","CGVectorValue"):
            // ARM64 passes these homogeneous double aggregates in d0...d3.
            let boxing = selector.hasPrefix("valueWith")
            let name = boxing ? String(selector.dropFirst(9).dropLast()) : String(selector.dropLast(5))
            let count = name == "CGRect" || name == "UIEdgeInsets" ? 4 : 2
            if boxing {
                let value = try make("NSValue")
                for i in 0..<count { attributes[value,default:[:]][name+String(i)] = cpu.fp[i] }
                cpu.x[0] = value
            } else {
                for i in 0..<count {
                    guard let component = attributes[object]?[name+String(i)] else { throw Stop("NSValue 型不一致") }
                    cpu.fp[i] = component
                    cpu.fpHigh[i] = 0
                }
            }
        case ("NSValue","valueWithPointer:"), ("NSValue","valueWithNonretainedObject:"):
            let value = try make(kind)
            attributes[value] = ["guestPointer":arg]
            cpu.x[0] = value
        case ("NSValue","pointerValue"), ("NSValue","nonretainedObjectValue"):
            guard let raw = attributes[object]?["guestPointer"] else { throw Stop("NSValue 型不一致") }
            cpu.x[0] = raw
        case ("NSValue","copy"), ("NSValue","copyWithZone:"): cpu.x[0] = object
        case ("NSNumber","initWithLong:"), ("NSNumber","initWithUnsignedLong:"),
             ("NSNumber","initWithChar:"), ("NSNumber","initWithUnsignedChar:"),
             ("NSNumber","initWithShort:"), ("NSNumber","initWithUnsignedShort:"),
             ("NSNumber","initWithInt:"), ("NSNumber","initWithUnsignedInt:"),
             ("NSNumber","initWithBool:"), ("NSNumber","initWithInteger:"),
             ("NSNumber","initWithUnsignedInteger:"), ("NSNumber","initWithLongLong:"),
             ("NSNumber","initWithUnsignedLongLong:"), ("NSNumber","initWithDouble:"), ("NSNumber","initWithFloat:"):
            // NSNumber is a class cluster. Use the same typed result as the
            // matching constructor, including truncation and signedness.
            return try foundation("number"+selector.dropFirst(4),object,kind,arg)
        case ("NSNumber","numberWithDouble:"), ("NSNumber","numberWithFloat:"),
             ("NSUserDefaults","setDouble:forKey:"), ("NSUserDefaults","setFloat:forKey:"):
            let value = try make("NSNumber")
            let number = selector.contains("Float") ? Double(Float(bitPattern:UInt32(truncatingIfNeeded:cpu.fp[0]))) :
                Double(bitPattern:UInt64(truncatingIfNeeded:cpu.fp[0]))
            collection.numberTypes[value] = selector.contains("Float") ? 102 : 100 // f, d
            collection.floating[value] = number
            collection.numbers[value] = NSNumber(value:number).intValue
            if kind == "NSUserDefaults" {
                let k = try key(arg)
                collection.dictionaries[collection.domains[object] ?? object,default:[:]][k] = value
            } else { cpu.x[0] = value }
        case ("NSNumber","doubleValue"), ("NSNumber","floatValue"),
             ("NSUserDefaults","doubleForKey:"), ("NSUserDefaults","floatForKey:"):
            var id = object
            if kind == "NSUserDefaults" {
                let k = try key(arg)
                id = collection.dictionaries[collection.domains[object] ?? object]?[k] ?? collection.registration[k] ?? 0
            }
            let value = try collection.floating[id] ?? Double(numberValue(id) ?? 0)
            cpu.fp[0] = selector.hasPrefix("float") ? Int(Float(value).bitPattern) : Int(truncatingIfNeeded:value.bitPattern)
            cpu.fpHigh[0] = 0
        case ("NSNumber","stringValue"), ("NSNumber","description"):
            guard let value = try numberValue(object) else { return false }
            let result:String
            if let real = collection.floating[object] {
                result = collection.numberTypes[object] == 102 ? NSNumber(value:Float(real)).stringValue : NSNumber(value:real).stringValue
            } else if collection.numberTypes[object] == 81 {
                result = String(UInt(bitPattern:value))
            } else { result = String(value) }
            cpu.x[0] = try property(result)
        case ("NSNumber","objCType"):
            guard try numberValue(object) != nil else { return false }
            let code = collection.numberTypes[object] ?? 113 // q
            if collection.typeNames[code] == nil {
                let name = try cpu.reserve(2)
                try cpu.write(name,Int(code),2)
                collection.typeNames[code] = name
            }
            cpu.x[0] = collection.typeNames[code]!
        case ("NSNumber","numberWithLong:"), ("NSNumber","numberWithUnsignedLong:"),
             ("NSNumber","numberWithChar:"), ("NSNumber","numberWithUnsignedChar:"),
             ("NSNumber","numberWithShort:"), ("NSNumber","numberWithUnsignedShort:"),
             ("NSNumber","numberWithInt:"), ("NSNumber","numberWithUnsignedInt:"),
             ("NSNumber","numberWithBool:"), ("NSNumber","numberWithInteger:"),
             ("NSNumber","numberWithUnsignedInteger:"), ("NSNumber","numberWithLongLong:"),
             ("NSNumber","numberWithUnsignedLongLong:"):
            let value = try make("NSNumber")
            let encoding:[String:UInt8] = ["numberWithBool:":99, "numberWithInt:":105, "numberWithUnsignedInt:":73,
                "numberWithUnsignedInteger:":81, "numberWithUnsignedLongLong:":81, "numberWithUnsignedLong:":81,
                "numberWithChar:":99, "numberWithUnsignedChar:":67, "numberWithShort:":115, "numberWithUnsignedShort:":83]
            collection.numberTypes[value] = encoding[selector] ?? 113
            switch selector {
            case "numberWithBool:":
                collection.numbers[value] = arg & 1
                attributes[value,default:[:]]["boolean"] = 1
            case "numberWithChar:": collection.numbers[value] = Int(Int8(truncatingIfNeeded:arg))
            case "numberWithShort:": collection.numbers[value] = Int(Int16(truncatingIfNeeded:arg))
            case "numberWithUnsignedChar:": collection.numbers[value] = arg & 255
            case "numberWithUnsignedShort:": collection.numbers[value] = arg & 65535
            case "numberWithInt:": collection.numbers[value] = Int(Int32(truncatingIfNeeded:arg))
            case "numberWithUnsignedInt:": collection.numbers[value] = arg & 0xffffffff
            default: collection.numbers[value] = arg
            }
            cpu.x[0] = value
        case ("NSNumber","shortValue"), ("NSNumber","unsignedShortValue"),
             ("NSNumber","charValue"), ("NSNumber","unsignedCharValue"),
             ("NSNumber","longValue"), ("NSNumber","unsignedLongValue"),
             ("NSNumber","intValue"), ("NSNumber","unsignedIntValue"), ("NSNumber","boolValue"),
             ("NSNumber","integerValue"), ("NSNumber","unsignedIntegerValue"),
             ("NSNumber","longLongValue"), ("NSNumber","unsignedLongLongValue"):
            guard let value = try numberValue(object) else { return false }
            switch selector {
            case "boolValue": cpu.x[0] = value == 0 ? 0 : 1
            case "charValue": cpu.x[0] = Int(Int8(truncatingIfNeeded:value)) & 0xffffffff
            case "unsignedCharValue": cpu.x[0] = value & 255
            case "shortValue": cpu.x[0] = Int(Int16(truncatingIfNeeded:value)) & 0xffffffff
            case "unsignedShortValue": cpu.x[0] = value & 65535
            case "intValue","unsignedIntValue": cpu.x[0] = value & 0xffffffff
            default: cpu.x[0] = value
            }
        case ("NSArray","arrayWithObjects:count:"), ("NSMutableArray","arrayWithObjects:count:"),
             ("NSArray","initWithObjects:count:"), ("NSMutableArray","initWithObjects:count:"):
            try charge(second)
            let id = try selector.hasPrefix("init") ? object : make(kind)
            collection.arrays[id] = try (0..<second).map { try collectionElement(cpu.read(arg &+ ($0*8),8)) }
            cpu.x[0] = id
        case ("NSMutableArray","initWithCapacity:"), ("NSMutableSet","initWithCapacity:"),
             ("NSMutableOrderedSet","initWithCapacity:"), ("NSMutableDictionary","initWithCapacity:"):
            guard (0...65536).contains(arg) else { throw Stop("コレクションの容量超過") }
            if kind == "NSMutableDictionary" { collection.dictionaries[object] = [:] }
            else { collection.arrays[object] = [] }
            cpu.x[0] = object
        case ("NSMutableSet","copy"), ("NSMutableSet","copyWithZone:"), ("NSSet","copy"), ("NSSet","copyWithZone:"),
             ("NSMutableSet","mutableCopy"), ("NSSet","mutableCopy"),
             ("NSMutableOrderedSet","copy"), ("NSMutableOrderedSet","copyWithZone:"), ("NSOrderedSet","copy"), ("NSOrderedSet","copyWithZone:"),
             ("NSOrderedSet","mutableCopy"), ("NSMutableOrderedSet","mutableCopy"):
            let prefix = selector == "mutableCopy" ? "NSMutable" : "NS"
            let set = try make(prefix + (kind.hasSuffix("OrderedSet") ? "OrderedSet" : "Set"))
            collection.arrays[set] = collection.arrays[object] ?? []
            cpu.x[0] = set
        case ("NSSet","anyObject"), ("NSMutableSet","anyObject"), ("NSHashTable","anyObject"):
            cpu.x[0] = collection.arrays[object]?.first ?? 0
        case ("NSMutableArray","copy"), ("NSMutableArray","copyWithZone:"),
             ("NSArray","mutableCopy"), ("NSMutableArray","mutableCopy"):
            let array = try make(selector == "mutableCopy" ? "NSMutableArray" : "NSArray")
            let elements = collection.arrays[object] ?? []
            try charge(elements.count)
            collection.arrays[array] = elements
            cpu.x[0] = array
        case ("NSArray","array"), ("NSMutableArray","array"), ("NSMutableArray","arrayWithCapacity:"):
            cpu.x[0] = try make(kind)
        case ("NSDictionary","dictionary"), ("NSMutableDictionary","dictionary"), ("NSMutableDictionary","dictionaryWithCapacity:"):
            let result = try make(kind)
            collection.dictionaries[result] = [:]
            cpu.x[0] = result
        case ("NSDictionary","keysOfEntriesPassingTest:"), ("NSMutableDictionary","keysOfEntriesPassingTest:"),
             ("NSDictionary","keysOfEntriesWithOptions:passingTest:"), ("NSMutableDictionary","keysOfEntriesWithOptions:passingTest:"),
             ("NSDictionary","enumerateKeysAndObjectsUsingBlock:"), ("NSMutableDictionary","enumerateKeysAndObjectsUsingBlock:"),
             ("NSDictionary","enumerateKeysAndObjectsWithOptions:usingBlock:"), ("NSMutableDictionary","enumerateKeysAndObjectsWithOptions:usingBlock:"),
             ("NSArray","enumerateObjectsUsingBlock:"), ("NSMutableArray","enumerateObjectsUsingBlock:"),
             ("NSArray","enumerateObjectsWithOptions:usingBlock:"), ("NSMutableArray","enumerateObjectsWithOptions:usingBlock:"),
             ("NSOrderedSet","enumerateObjectsUsingBlock:"), ("NSMutableOrderedSet","enumerateObjectsUsingBlock:"),
             ("NSSet","enumerateObjectsUsingBlock:"), ("NSMutableSet","enumerateObjectsUsingBlock:"),
             ("NSSet","enumerateObjectsWithOptions:usingBlock:"), ("NSMutableSet","enumerateObjectsWithOptions:usingBlock:"),
             ("NSCountedSet","enumerateObjectsUsingBlock:"), ("NSCountedSet","enumerateObjectsWithOptions:usingBlock:"),
             ("NSOrderedCollectionDifference","countByEnumeratingWithState:objects:count:"),
             ("NSEnumerator","countByEnumeratingWithState:objects:count:"),
             ("NSDirectoryEnumerator","countByEnumeratingWithState:objects:count:"),
             ("NSMapTable","countByEnumeratingWithState:objects:count:"),
             ("NSDictionary","keysSortedByValueUsingSelector:"), ("NSMutableDictionary","keysSortedByValueUsingSelector:"),
             ("NSDictionary","allKeys"), ("NSMutableDictionary","allKeys"),
             ("NSDictionary","allKeysForObject:"), ("NSMutableDictionary","allKeysForObject:"),
             ("NSDictionary","allValues"), ("NSMutableDictionary","allValues"),
             ("NSDictionary","objectEnumerator"), ("NSMutableDictionary","objectEnumerator"),
             ("NSDictionary","keyEnumerator"), ("NSMutableDictionary","keyEnumerator"),
             ("NSDictionary","countByEnumeratingWithState:objects:count:"),
             ("NSMutableDictionary","countByEnumeratingWithState:objects:count:"),
             ("NSHashTable","countByEnumeratingWithState:objects:count:"), ("NSMutableOrderedSet","countByEnumeratingWithState:objects:count:"),
             ("NSOrderedSet","countByEnumeratingWithState:objects:count:"), ("NSMutableSet","countByEnumeratingWithState:objects:count:"), ("NSSet","countByEnumeratingWithState:objects:count:"), ("NSMutableArray","countByEnumeratingWithState:objects:count:"),
             ("NSArray","countByEnumeratingWithState:objects:count:"):
            let items:[Int]
            if kind == "NSMapTable" {
                let entries = collection.dictionaries[object] ?? [:]
                guard entries.count <= 16384 else { throw Stop("NSMapTable の列挙上限") }
                items = try entries.keys.sorted().map { raw in
                    guard let key = Int(raw), key != 0 else { throw Stop("NSMapTable のキー不正") }
                    return key
                }
            } else if kind.hasSuffix("Dictionary") {
                let dict = collection.dictionaries[object] ?? [:]
                let byValue = selector == "keysSortedByValueUsingSelector:"
                var keys = dict.keys.sorted()
                if selector == "allKeysForObject:" {
                    try charge(keys.count)
                    keys = try keys.filter { try equal(dict[$0] ?? 0,arg) }
                }
                if byValue {
                    let method = try selectorName(arg)
                    guard ["compare:","caseInsensitiveCompare:","localizedCompare:","localizedCaseInsensitiveCompare:"].contains(method) else {
                        throw Stop("未対応の辞書の比較メソッド " + method)
                    }
                    try charge(keys.count)
                    try keys.sort { l,r in
                        guard let a = dict[l], let b = dict[r] else { throw Stop("辞書の値がありません") }
                        if a == b { return false }
                        if method == "compare:" {
                            if let x = collection.dates[a], let y = collection.dates[b] { return x < y }
                            if let x = try numberValue(a), let y = try numberValue(b) {
                                func number(_ ref:Int,_ integer:Int) -> NSNumber {
                                    if let real = collection.floating[ref] { return NSNumber(value:real) }
                                    if collection.numberTypes[ref] == 81 { return NSNumber(value:UInt(bitPattern:integer)) }
                                    return NSNumber(value:integer)
                                }
                                return number(a,x).compare(number(b,y)) == .orderedAscending
                            }
                        }
                        guard type(a).hasSuffix("String"), type(b).hasSuffix("String") else {
                            throw Stop("未対応の辞書の値の比較 " + type(a) + " と " + type(b))
                        }
                        let x = try text(a), y = try text(b)
                        switch method {
                        case "caseInsensitiveCompare:": return x.caseInsensitiveCompare(y) == .orderedAscending
                        case "localizedCaseInsensitiveCompare:": return x.localizedCaseInsensitiveCompare(y) == .orderedAscending
                        case "localizedCompare:": return x.localizedCompare(y) == .orderedAscending
                        default: return x < y
                        }
                    }
                }
                items = try keys.map { key in
                    if selector == "allValues" || selector == "objectEnumerator" { return dict[key] ?? 0 }
                    if let k = originalKeys[object]?[key] { return k }
                    let k:Int
                    if key.first == "s" { k = try property(String(key.dropFirst())) }
                    else if key.first == "n", let n = Int(key.dropFirst()) { k = try property(n) }
                    else if key.first == "p", let p = Int(key.dropFirst()) { k = p }
                    else { throw Stop("辞書のキーがありません") }
                    originalKeys[object,default:[:]][key] = k
                    return k
                }
                let iterator = selector.hasSuffix("Enumerator")
                if byValue || selector.hasPrefix("all") || iterator {
                    if iterator { try charge(items.count) }
                    let list = try make(iterator ? "NSEnumerator" : "NSArray")
                    collection.arrays[list] = items
                    cpu.x[0] = list
                    return true
                }
            } else { items = collection.arrays[object] ?? [] }
            let filtering = selector.hasPrefix("keysOfEntries")
            if filtering || selector.hasPrefix("enumerate") {
                let options = selector.contains("WithOptions:") ? arg : 0
                let block = selector.contains("WithOptions:") ? second : arg
                guard options & ~3 == 0, block != 0, items.count <= 16384 else { throw Stop("列挙条件または要素数の上限") }
                let entry = try cpu.read(block &+ 16,8), stop = try cpu.reserve(1)
                try cpu.write(stop,0,1)
                let dict = collection.dictionaries[object]
                var matches = [Int]()
                if filtering {
                    guard entry != 0 else { throw Stop("辞書の判定ブロックが不正です") }
                    try charge(items.count)
                }
                let unordered = kind == "NSSet" || kind == "NSMutableSet" || kind == "NSCountedSet"
                for i in items.indices {
                    let index = !unordered && options & 2 != 0 ? items.count-1-i : i
                    let item = items[index]
                    var value = index
                    if kind.hasSuffix("Dictionary") {
                        guard let objectValue = try dict?[key(item)] else { throw Stop("辞書要素の不整合") }
                        value = objectValue
                    }
                    if unordered { try runBlockHelper(entry,block,item,stop) }
                    else {
                        let result = try runBlockHelper(entry,block,item,value,stop)
                        if filtering && result & 0xff != 0 { matches.append(item) }
                    }
                    if try cpu.read(stop,1) != 0 { break }
                }
                if filtering {
                    let set = try make("NSSet")
                    collection.arrays[set] = matches
                    cpu.x[0] = set
                }
                return true
            }
            let directory = kind == "NSDirectoryEnumerator"
            let iterator = directory || kind == "NSEnumerator"
            let start = try iterator ? attributes[object]?["index"] ?? 0 : cpu.read(arg,8)
            guard (0...items.count).contains(start), cpu.x[4] >= 0 else { throw Stop("不正な列挙状態") }
            // Keep the current directory available for skipDescendants.
            let count = min(directory ? min(cpu.x[4],1) : cpu.x[4],items.count-start)
            for i in 0..<count { try cpu.write(second &+ (8*i),items[start+i],8) }
            if iterator { attributes[object,default:[:]]["index"] = start+count }
            if directory { attributes[object]?["current"] = count == 1 ? items[start] : 0 }
            try cpu.write(arg,start+count,8)
            try cpu.write(arg &+ 8,second,8)
            try cpu.write(arg &+ 16,object &+ 128,8)
            cpu.x[0] = count
        case ("NSPredicate","predicateWithFormat:"):
            let predicate = try make("NSPredicate")
            collection.predicates[predicate] = try parseGuestPredicate(arg)
            cpu.x[0] = predicate
        case ("NSPredicate","copy"), ("NSPredicate","copyWithZone:"): cpu.x[0] = object
        case ("NSPredicate","predicateWithBlock:"):
            let (entry,block) = try copyGuestBlock(arg)
            let predicate = try make("NSPredicate")
            attributes[predicate] = ["predicateEntry":entry,"predicateBlock":block]
            cpu.x[0] = predicate
        case ("NSPredicate","evaluateWithObject:"), ("NSPredicate","evaluateWithObject:substitutionVariables:"),
             ("NSArray","filteredArrayUsingPredicate:"), ("NSMutableArray","filteredArrayUsingPredicate:"),
             ("NSSet","filteredSetUsingPredicate:"), ("NSMutableSet","filteredSetUsingPredicate:"),
             ("NSMutableSet","filterUsingPredicate:"), ("NSMutableArray","filterUsingPredicate:"):
            let single = kind == "NSPredicate"
            let predicate = single ? object : arg
            func matches(_ item:Int,_ variables:Int) throws -> Bool {
                if let comparison = collection.predicates[predicate] { return try compareGuest(item,comparison) }
                guard let entry = attributes[predicate]?["predicateEntry"], let block = attributes[predicate]?["predicateBlock"] else {
                    throw Stop("未対応の検索条件です")
                }
                return try runBlockHelper(entry,block,item,variables) & 1 == 1
            }
            if single {
                let vars = selector.hasSuffix("substitutionVariables:") ? second : 0
                cpu.x[0] = try matches(arg,vars) ? 1 : 0
            } else {
                let source = try elements(object)
                guard source.count <= 4096 else { throw Stop("絞り込み件数の上限") }
                let matched = try source.filter { try matches($0,0) }
                let target = try selector == "filterUsingPredicate:" ? object : make(kind.hasSuffix("Set") ? "NSSet" : "NSArray")
                if target != object { try charge(matched.count) }
                collection.arrays[target] = matched
                cpu.x[0] = target
            }
        case ("NSSortDescriptor","initWithKey:ascending:"), ("NSSortDescriptor","sortDescriptorWithKey:ascending:"):
            let descriptor = try selector.hasPrefix("init") ? object : make(kind)
            attributes[descriptor] = ["key":arg,"ascending":second & 1]
            cpu.x[0] = descriptor
        case ("NSSortDescriptor","key"), ("NSSortDescriptor","ascending"):
            cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("NSArray","sortedArrayUsingComparator:"), ("NSMutableArray","sortedArrayUsingComparator:"),
             ("NSMutableArray","sortUsingComparator:"),
             ("NSArray","sortedArrayWithOptions:usingComparator:"), ("NSMutableArray","sortedArrayWithOptions:usingComparator:"),
             ("NSMutableArray","sortWithOptions:usingComparator:"),
             ("NSArray","sortedArrayUsingSelector:"), ("NSMutableArray","sortedArrayUsingSelector:"),
             ("NSMutableArray","sortUsingSelector:"):
            let comparison = try selector.hasSuffix("Selector:") ? selectorName(arg) : nil
            if let comparison, ["compare:","caseInsensitiveCompare:","localizedCompare:","localizedCaseInsensitiveCompare:"].contains(comparison) {
                fallthrough
            }
            let withOptions = selector.contains("WithOptions:")
            let block = withOptions ? second : arg
            let source = try elements(object)
            guard source.count <= 4096, block != 0, !withOptions || arg & ~17 == 0 else {
                throw Stop("ソート件数の上限または未対応の比較オプション")
            }
            let entry = try comparison == nil ? cpu.read(block &+ 16,8) : 0
            // Merge by index with a bounded number of comparisons even when
            // the guest comparator is inconsistent or sees equal elements.
            var sorted = source, width = 1
            while width < sorted.count {
                var merged = [Int]()
                merged.reserveCapacity(sorted.count)
                for start in stride(from:0,to:sorted.count,by:2*width) {
                    let middle = min(start+width,sorted.count), end = min(start+2*width,sorted.count)
                    var i = start, j = middle
                    while i < middle && j < end {
                        let result:Int
                        if let comparison {
                            let left = sorted[i]
                            guard comparison.hasSuffix(":"), !comparison.dropLast().contains(":"),
                                  let cls = classIDs[type(left)],
                                  let method = try inheritedMethod(cls,comparison,isClass:false) else {
                                throw Stop("未対応の比較メソッド " + comparison)
                            }
                            result = try runBlockHelper(method,left,arg,sorted[j])
                        } else { result = try runBlockHelper(entry,block,sorted[i],sorted[j]) }
                        if result <= 0 { merged.append(sorted[i]); i += 1 }
                        else { merged.append(sorted[j]); j += 1 }
                    }
                    merged.append(contentsOf:sorted[i..<middle])
                    merged.append(contentsOf:sorted[j..<end])
                }
                sorted = merged
                width *= 2
            }
            let target = try selector.hasPrefix("sorted") ? make("NSArray") : object
            if target != object { try charge(source.count) }
            else if collection.arrays[object] ?? [] != source { throw Stop("ソート中に配列が変更されました") }
            collection.arrays[target] = sorted
            cpu.x[0] = target
        case ("NSArray","sortedArrayUsingDescriptors:"), ("NSMutableArray","sortedArrayUsingDescriptors:"),
             ("NSMutableArray","sortUsingDescriptors:"):
            let comparison = try selector.hasSuffix("Selector:") ? selectorName(arg) : nil
            let source = try elements(object), descriptors = try comparison == nil ? elements(arg) : [0]
            guard source.count <= 4096, descriptors.count <= 16 else { throw Stop("ソート件数の上限") }
            var order = Array(source.indices)
            for descriptor in descriptors.reversed() {
                let state = comparison == nil ? attributes[descriptor] : ["key":0,"ascending":1]
                guard let state, let key = state["key"] else { throw Stop("ソート条件が不明です") }
                let field = try text(key)
                let values = try source.map { item -> Int in
                    if field == "self" || field.isEmpty { return item }
                    if type(item).hasSuffix("Dictionary") { return collection.dictionaries[item]?["s"+field] ?? 0 }
                    return try objectProperty(item,key:field)
                }
                try order.sort { i,j in
                    let a = values[i], b = values[j]
                    if a == b { return false }
                    let ascending = state["ascending"] == 1
                    if a == 0 || b == 0 { return ascending ? a == 0 : b == 0 }
                    if let left = try numberValue(a), let right = try numberValue(b) {
                        return ascending ? left < right : left > right
                    }
                    guard type(a) == "NSString", type(b) == "NSString" else { throw Stop("未対応のソート型") }
                    let left = try text(a), right = try text(b)
                    switch comparison {
                    case "caseInsensitiveCompare:": return left.caseInsensitiveCompare(right) == .orderedAscending
                    case "localizedCaseInsensitiveCompare:": return left.localizedCaseInsensitiveCompare(right) == .orderedAscending
                    case "localizedCompare:": return left.localizedCompare(right) == .orderedAscending
                    default: return ascending ? left < right : left > right
                    }
                }
            }
            let target = try selector.hasPrefix("sortUsing") ? object : make("NSArray")
            if target != object { try charge(source.count) }
            collection.arrays[target] = order.map { source[$0] }
            cpu.x[0] = target
        case ("NSArray","componentsJoinedByString:"), ("NSMutableArray","componentsJoinedByString:"):
            let separator = try text(arg), source = try elements(object)
            var result = ""
            for (i,item) in source.enumerated() {
                let part:String
                if let value = try numberValue(item) { part = String(value) }
                else if type(item) == "NSString" || type(item) == "NSMutableString" { part = try text(item) }
                else { throw Stop("未対応の文字列結合要素 " + type(item)) }
                let size = result.utf8.count + part.utf8.count + (i == 0 ? 0 : separator.utf8.count)
                guard size <= min(cpu.remainingTransfer,262144) else { throw Stop("文字列結合の上限") }
                if i > 0 { result += separator }
                result += part
            }
            cpu.remainingTransfer -= result.utf8.count
            cpu.x[0] = try property(result)
        case ("NSArray","valueForKey:"), ("NSMutableArray","valueForKey:"),
             ("NSOrderedSet","valueForKey:"), ("NSMutableOrderedSet","valueForKey:"):
            let key = try text(arg)
            let ordered = kind.hasSuffix("OrderedSet")
            let items = collection.arrays[object] ?? []
            try charge(items.count)
            let result = try make(ordered ? "NSOrderedSet" : "NSArray")
            var seen = Set<String>()
            var values = [Int]()
            for item in items {
                var value:Int
                let name = type(item)
                if key == "self" { value = item }
                else if name == "NSDictionary" || name == "NSMutableDictionary" {
                    value = collection.dictionaries[item]?["s"+key] ?? 0
                } else {
                    value = try objectProperty(item,key:key)
                }
                if ordered {
                    guard value != 0, try seen.insert(setKey(value)).inserted else { continue }
                } else if value == 0 {
                    if ui.nullObject == 0 { ui.nullObject = try make("NSNull") }
                    value = ui.nullObject
                }
                values.append(value)
            }
            collection.arrays[result] = values
            cpu.x[0] = result
        case ("NSOrderedSet","firstObject"), ("NSMutableOrderedSet","firstObject"),
             ("NSArray","firstObject"), ("NSMutableArray","firstObject"):
            cpu.x[0] = collection.arrays[object]?.first ?? 0
        case ("NSOrderedSet","lastObject"), ("NSMutableOrderedSet","lastObject"),
             ("NSArray","lastObject"), ("NSMutableArray","lastObject"):
            cpu.x[0] = collection.arrays[object]?.last ?? 0
        case ("NSHashTable","removeAllObjects"), ("NSMutableSet","removeAllObjects"),
             ("NSMutableOrderedSet","removeAllObjects"), ("NSMutableArray","removeAllObjects"):
            collection.arrays[object] = []
            try cpu.write(object &+ 128,0,8)
        case ("NSArray","makeObjectsPerformSelector:"), ("NSMutableArray","makeObjectsPerformSelector:"),
             ("NSArray","makeObjectsPerformSelector:withObject:"), ("NSMutableArray","makeObjectsPerformSelector:withObject:"):
            guard arg != 0 else { throw Stop("配列のセレクターがありません") }
            let name = try selectorName(arg), hasArgument = selector.hasSuffix("withObject:")
            guard !name.isEmpty, name.filter({ $0 == ":" }).count == (hasArgument ? 1 : 0),
                  !hasArgument || name.hasSuffix(":") else { throw Stop("配列のセレクター引数が不正です") }
            let receivers = try elements(object)
            guard receivers.count <= 4096, !receivers.contains(0) else { throw Stop("呼び出し対象の配列が不正です") }
            // Send through the guest dispatcher so inherited methods, categories and
            // guest IMPs run with the normal calling convention and instruction budget.
            if !receivers.isEmpty && collection.arrayMessageEntry == 0 {
                let entry = try cpu.reserve(8)
                image.imports[entry] = "_objc_msgSend"
                collection.arrayMessageEntry = entry
            }
            let entry = collection.arrayMessageEntry
            if let worker = scheduler.active, cpu.atWorkerRoot, !receivers.isEmpty {
                guard worker.messageBatches.count < 16 else { throw Stop("配列の呼び出し階層上限") }
                if collection.nextArrayMessage == 0 {
                    let resume = try cpu.reserve(8)
                    image.imports[resume] = "playipa.nextArrayMessage"
                    collection.nextArrayMessage = resume
                }
                worker.messageBatches.append(.init(items:receivers[...],selector:arg,
                                                   argument:hasArgument ? second : 0,link:cpu.x[30]))
                try resumeArrayMessage()
                return true
            }
            for receiver in receivers {
                try runBlockHelper(entry,receiver,arg,hasArgument ? second : 0)
            }
        case ("NSArray","arrayByAddingObject:"), ("NSMutableArray","arrayByAddingObject:"),
             ("NSArray","arrayByAddingObjectsFromArray:"), ("NSMutableArray","arrayByAddingObjectsFromArray:"):
            guard arg != 0 else { throw Stop("配列に nil は追加できません") }
            let prefix = try elements(object)
            let suffix:[Int]
            if selector == "arrayByAddingObject:" { suffix = [collectionElement(arg)] }
            else {
                guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(arg)) else {
                    throw Stop("追加元が配列ではありません")
                }
                suffix = try elements(arg)
            }
            try charge(prefix.count + suffix.count)
            let result = try make("NSArray")
            collection.arrays[result] = prefix + suffix
            cpu.x[0] = result
        case ("NSMutableArray","setArray:"):
            guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(arg)) else {
                throw Stop("置き換え元には配列が必要です")
            }
            if object == arg { return true }
            let items = try elements(arg)
            // Capture the source before replacing the receiver. Replacement
            // retains the elements and only growth needs additional slots.
            let growth = max(0,items.count - (collection.arrays[object]?.count ?? 0))
            try charge(growth)
            try cpu.write(object &+ 128,cpu.read(object &+ 128,8) &+ 1,8)
            collection.arrays[object] = items
        case ("NSMutableArray","addObjectsFromArray:"):
            let items = try elements(arg)
            try charge(items.count)
            collection.arrays[object,default:[]].append(contentsOf:items)
        case ("NSMutableArray","removeObject:"), ("NSMutableArray","removeObjectIdenticalTo:"):
            let items = collection.arrays[object] ?? []
            if selector == "removeObjectIdenticalTo:" {
                collection.arrays[object] = items.filter { $0 != arg }
            } else {
                collection.arrays[object] = try items.filter { try !equal($0,arg) }
            }
        case ("NSMutableArray","removeLastObject"):
            _ = collection.arrays[object]?.popLast()
        case ("NSArray","differenceFromArray:"), ("NSArray","differenceFromArray:withOptions:"),
             ("NSMutableArray","differenceFromArray:"), ("NSMutableArray","differenceFromArray:withOptions:"):
            guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(arg)) else { throw Stop("差分の比較元には配列が必要です") }
            cpu.x[0] = try arrayDifference(from:elements(arg),to:elements(object),
                                          options:selector == "differenceFromArray:" ? 0 : second) { a,b in
                try equal(a,b)
            }
        case ("NSOrderedCollectionDifference","hasChanges"), ("NSOrderedCollectionDifference","insertions"),
             ("NSOrderedCollectionDifference","removals"), ("NSOrderedCollectionChange","object"),
             ("NSOrderedCollectionChange","index"), ("NSOrderedCollectionChange","associatedIndex"),
             ("NSOrderedCollectionChange","changeType"):
            guard let value = attributes[object]?[selector] else { throw Stop("差分情報がありません") }
            cpu.x[0] = value
        case ("NSMutableArray","insertObjects:atIndexes:"), ("NSMutableArray","replaceObjectsAtIndexes:withObjects:"),
             ("NSArray","objectsAtIndexes:"), ("NSMutableArray","objectsAtIndexes:"):
            let inserting = selector == "insertObjects:atIndexes:"
            let reading = selector == "objectsAtIndexes:"
            let set = inserting ? second : arg
            guard ["NSIndexSet","NSMutableIndexSet"].contains(type(set)) else { throw Stop("IndexSet が必要です") }
            let indexes = collection.indexSets[set] ?? IndexSet()
            let original = try elements(object)
            guard indexes.count <= 4096, (indexes.first ?? 0) >= 0,
                  (indexes.last ?? -1) < original.count + (inserting ? indexes.count : 0)
            else { throw Stop("配列の範囲外") }
            if reading {
                try charge(indexes.count)
                let copy = try make("NSArray")
                collection.arrays[copy] = indexes.map { original[$0] }
                cpu.x[0] = copy
                return true
            }
            let source = inserting ? arg : second
            guard ["NSArray","NSMutableArray","NSConstantArray"].contains(type(source)) else { throw Stop("配列が必要です") }
            let values = try elements(source)
            guard values.count == indexes.count else { throw Stop("配列とインデックスの件数が異なります") }
            if !values.isEmpty {
                var result = [Int]()
                if inserting {
                    // Indexes refer to the final array, even for self insertion.
                    try charge(values.count)
                    result.reserveCapacity(original.count+values.count)
                    var next = 0
                    for i in 0..<(original.count+values.count) {
                        if indexes.contains(i) { result.append(values[next]); next += 1 }
                        else { result.append(original[i-next]) }
                    }
                } else {
                    result = original
                    for (i,value) in zip(indexes,values) { result[i] = value }
                }
                try cpu.write(object &+ 128,cpu.read(object &+ 128,8) &+ 1,8)
                collection.arrays[object] = result
            }
            cpu.x[0] = 0
        case ("NSMutableArray","removeObjectsAtIndexes:"):
            guard ["NSIndexSet","NSMutableIndexSet"].contains(type(arg)) else { throw Stop("IndexSet が必要です") }
            if let indexes = collection.indexSets[arg], let last = indexes.last {
                let items = collection.arrays[object] ?? []
                // Validate against the original array before removing any elements.
                // Walk the array, not a guest-controlled range of arbitrary length.
                guard let first = indexes.first, first >= 0, last < items.count else { throw Stop("配列の範囲外") }
                try cpu.write(object &+ 128,cpu.read(object &+ 128,8) &+ 1,8)
                collection.arrays[object] = items.enumerated().compactMap {
                    indexes.contains($0.offset) ? nil : $0.element
                }
            }
            cpu.x[0] = 0
        case ("NSMutableArray","removeObjectAtIndex:"), ("NSMutableOrderedSet","removeObjectAtIndex:"):
            guard collection.arrays[object]?.indices.contains(arg) == true else { throw Stop("配列の範囲外") }
            collection.arrays[object]?.remove(at:arg)
        case ("NSMutableArray","insertObject:atIndex:"):
            guard arg != 0, (0...(collection.arrays[object]?.count ?? 0)).contains(second) else { throw Stop("配列の範囲外") }
            try charge(1)
            collection.arrays[object,default:[]].insert(collectionElement(arg),at:second)
        case ("NSMutableArray","arrayWithArray:"), ("NSArray","arrayWithArray:"),
             ("NSMutableArray","initWithArray:copyItems:"), ("NSArray","initWithArray:copyItems:"),
             ("NSMutableArray","initWithArray:"), ("NSArray","initWithArray:"):
            let dest = try selector.hasPrefix("init") ? object : make(kind)
            let values = try elements(arg)
            try charge(values.count)
            let copy = selector.hasSuffix("copyItems:") && second & 255 != 0
            collection.arrays[dest] = try copy ? values.map(copyGuestObject) : values
            cpu.x[0] = dest
        case ("NSMutableArray","addObject:"):
            try charge(1)
            collection.arrays[object,default:[]].append(collectionElement(arg))
            // A removal followed by an append can restore the previous count.
            try cpu.write(object &+ 128,cpu.read(object &+ 128,8) &+ 1,8)
        case ("NSMutableSet","count"), ("NSSet","count"), ("NSArray","count"), ("NSMutableArray","count"):
            cpu.x[0] = collection.arrays[object]?.count ?? 0
        case ("NSArray","subarrayWithRange:"), ("NSMutableArray","subarrayWithRange:"),
             ("NSMutableArray","removeObjectsInRange:"):
            let values = try elements(object)
            guard arg >= 0, arg <= values.count, second >= 0, second <= values.count - arg else {
                throw Stop("配列の範囲外")
            }
            let range = arg..<(arg + second)
            if selector == "removeObjectsInRange:" {
                collection.arrays[object]?.removeSubrange(range)
            } else {
                try charge(second)
                let dest = try make("NSArray")
                collection.arrays[dest] = Array(values[range])
                cpu.x[0] = dest
            }
        case ("NSArray","objectAtIndex:"), ("NSMutableArray","objectAtIndex:"),
             ("NSArray","objectAtIndexedSubscript:"), ("NSMutableArray","objectAtIndexedSubscript:"):
            // NSArray subscripting is defined in terms of objectAtIndex:.
            // A guest subclass can keep all of its elements in another array.
            if selector == "objectAtIndexedSubscript:", let cls = classIDs[type(object)] {
                let command = cpu.x[1]
                defer { cpu.x[1] = command }
                if let entry = try inheritedMethod(cls,"objectAtIndex:",isClass:false) {
                    cpu.x[0] = try runBlockHelper(entry,object,registerSelector("objectAtIndex:"),arg)
                    return true
                }
            }
            guard let array = collection.arrays[object], array.indices.contains(arg) else { throw Stop("配列の範囲外") }
            cpu.x[0] = array[arg]
        case ("NSDictionary","initWithDictionary:copyItems:"), ("NSMutableDictionary","initWithDictionary:copyItems:"),
             ("NSDictionary","initWithDictionary:"), ("NSMutableDictionary","initWithDictionary:"),
             ("NSDictionary","dictionaryWithDictionary:"), ("NSMutableDictionary","dictionaryWithDictionary:"),
             ("NSDictionary","mutableCopy"), ("NSMutableDictionary","mutableCopy"), ("NSMutableDictionary","copy"):
            let copy = selector == "mutableCopy" || selector == "copy"
            let values = collection.dictionaries[copy ? object : arg] ?? [:]
            try charge(values.count)
            let destination = copy ? (selector == "copy" ? "NSDictionary" : "NSMutableDictionary") : kind
            let id = try selector.hasPrefix("init") ? object : make(destination)
            let copyItems = selector.hasSuffix("copyItems:") && second & 255 != 0
            collection.dictionaries[id] = try copyItems ? values.mapValues(copyGuestObject) : values
            originalKeys[id] = originalKeys[copy ? object : arg]
            cpu.x[0] = id
        case ("NSDictionary","dictionaryWithObjectsAndKeys:"), ("NSMutableDictionary","dictionaryWithObjectsAndKeys:"),
             ("NSDictionary","initWithObjectsAndKeys:"), ("NSMutableDictionary","initWithObjectsAndKeys:"),
             ("NSDictionary","dictionaryWithObject:forKey:"), ("NSMutableDictionary","dictionaryWithObject:forKey:"):
            let single = selector == "dictionaryWithObject:forKey:"
            var values = [String:Int]()
            var item = arg, cursor = cpu.x[31]
            while item != 0 {
                try charge(1)
                let ref = try single ? second : cpu.read(cursor,8)
                guard ref != 0, values.count < 4096 else { throw Stop("辞書のキーまたは件数が不正です") }
                values[try key(ref)] = item
                if single { break }
                item = try cpu.read(cursor &+ 8,8)
                cursor &+= 16
            }
            let ref = try selector.hasPrefix("init") ? object : make(kind)
            collection.dictionaries[ref] = values
            cpu.x[0] = ref
        case ("NSDictionary","dictionaryWithObjects:forKeys:count:"), ("NSMutableDictionary","dictionaryWithObjects:forKeys:count:"),
             ("NSDictionary","initWithObjects:forKeys:count:"), ("NSMutableDictionary","initWithObjects:forKeys:count:"):
            let count = cpu.x[4]
            try charge(count)
            var values = [String:Int](), keys = [String:Int]()
            for i in 0..<count {
                let keyID = try cpu.read(second &+ (i*8),8)
                let value = try cpu.read(arg &+ (i*8),8)
                guard keyID != 0, value != 0 else { throw Stop("辞書のキーまたは値が nil です") }
                let k = try key(keyID)
                keys[k] = keyID
                values[k] = value
            }
            let id = try selector.hasPrefix("init") ? object : make(kind)
            originalKeys[id] = keys
            collection.dictionaries[id] = values
            cpu.x[0] = id
        case ("NSMutableDictionary","setValue:forKey:"), ("NSUserDefaults","setValue:forKey:"), ("NSUserDefaults","setObject:forKey:"), ("NSMutableDictionary","setObject:forKey:"), ("NSMutableDictionary","setObject:forKeyedSubscript:"):
            try charge(1)
            let k = try key(second)
            if kind == "NSMutableDictionary" { originalKeys[object,default:[:]][k] = arg == 0 ? nil : second }
            collection.dictionaries[collection.domains[object] ?? object,default:[:]][k] = arg == 0 ? nil : arg
        case ("NSAttributedString","isEqual:"), ("NSMutableAttributedString","isEqual:"),
             ("NSAttributedString","isEqualToAttributedString:"), ("NSMutableAttributedString","isEqualToAttributedString:"),
             ("NSDictionary","isEqualToDictionary:"), ("NSMutableDictionary","isEqualToDictionary:"),
             ("NSDictionary","isEqual:"), ("NSMutableDictionary","isEqual:"),
             ("NSArray","isEqualToArray:"), ("NSMutableArray","isEqualToArray:"),
             ("NSArray","isEqual:"), ("NSMutableArray","isEqual:"),
             ("NSError","isEqual:"), ("NSNumber","isEqual:"), ("NSNumber","isEqualToNumber:"):
            cpu.x[0] = try equal(object,arg) ? 1 : 0
        case ("NSDictionary","count"), ("NSMutableDictionary","count"):
            cpu.x[0] = collection.dictionaries[object]?.count ?? 0
        case ("NSCache","setName:"):
            let copy = try arg == 0 ? 0 : property(text(arg))
            attributes[object,default:[:]]["name"] = copy
        case ("NSCache","name"):
            if attributes[object]?["name"] == nil {
                let empty = try property("")
                attributes[object,default:[:]]["name"] = empty
            }
            cpu.x[0] = attributes[object]?["name"] ?? 0
        case ("NSCache","setCountLimit:"), ("NSCache","setTotalCostLimit:"):
            guard arg >= 0 else { throw Stop("キャッシュ上限が範囲外です") }
            attributes[object,default:[:]][selector == "setCountLimit:" ? "countLimit" : "totalCostLimit"] = arg
            trimGuestCache(object)
        case ("NSCache","countLimit"), ("NSCache","totalCostLimit"):
            cpu.x[0] = attributes[object]?[selector] ?? 0
        case ("NSCache","setObject:forKey:"), ("NSCache","setObject:forKey:cost:"):
            guard arg != 0, second != 0 else { throw Stop("空のキャッシュ項目") }
            let k = try key(second)
            let cost = selector.hasSuffix("cost:") ? cpu.x[4] : 0
            guard cost >= 0 else { throw Stop("キャッシュのコストが範囲外です") }
            if collection.dictionaries[object]?[k] == nil { try charge(1) }
            removeGuestCacheCost(object,k)
            let limit = attributes[object]?["totalCostLimit"] ?? 0
            if limit == 0 || cost <= limit {
                trimGuestCache(object,adding:cost)
                collection.dictionaries[object,default:[:]][k] = arg
                collection.cacheCosts[object,default:[:]][k] = cost
                attributes[object,default:[:]]["cacheCost",default:0] += cost
                trimGuestCache(object)
            } else { collection.dictionaries[object]?[k] = nil }
        case ("NSCache","removeObjectForKey:"), ("NSMutableDictionary","removeObjectForKey:"):
            let k = try key(arg)
            if kind == "NSCache" { removeGuestCacheCost(object,k) }
            collection.dictionaries[object]?.removeValue(forKey:k)
            originalKeys[object]?.removeValue(forKey:k)
        case ("NSCache","removeAllObjects"), ("NSMutableDictionary","removeAllObjects"):
            if kind == "NSCache" {
                collection.cacheCosts[object] = nil
                attributes[object]?["cacheCost"] = nil
            }
            collection.dictionaries[object] = [:]
            originalKeys[object] = nil
        case ("NSDictionary","mutableCopy"), ("NSMutableDictionary","mutableCopy"),
             ("NSMutableDictionary","copy"), ("NSMutableDictionary","copyWithZone:"):
            let copy = try make(selector == "mutableCopy" ? "NSMutableDictionary" : "NSDictionary")
            originalKeys[copy] = originalKeys[object]
            collection.dictionaries[copy] = collection.dictionaries[object] ?? [:]
            cpu.x[0] = copy
        case ("NSDictionary","valueForKey:"), ("NSMutableDictionary","valueForKey:"):
            let name = try text(arg)
            guard !name.hasPrefix("@") else { throw Stop("未対応の KVC キー") }
            cpu.x[0] = collection.dictionaries[object]?["s" + name] ?? 0
        case ("NSCache","objectForKey:"), ("NSDictionary","objectForKey:"), ("NSMutableDictionary","objectForKey:"),
             ("NSDictionary","objectForKeyedSubscript:"), ("NSMutableDictionary","objectForKeyedSubscript:"):
            cpu.x[0] = try collection.dictionaries[object]?[key(arg)] ?? 0
        default: return false
        }
        return true
    }
}

extension UIKitGuest {
    private func formattedDescription(_ id:Int) throws -> String {
        guard let kind = objects[id] else { throw Stop("未対応の書式オブジェクト") }
        let registers = cpu.x
        defer { cpu.x = registers }
        if let cls = classIDs[kind], let imp = try inheritedMethod(cls,"description",isClass:false) {
            let result = try runBlockHelper(imp,id,registerSelector("description"))
            if result == 0 { return "(null)" }
            guard ["NSString","NSMutableString"].contains(type(result)) else { throw Stop("description の戻り値が不正です") }
            return try text(result)
        }
        if kind == "NSURL" || kind == "NSUUID" {
            if try foundation("description",id,kind,0), cpu.x[0] != 0 { return try text(cpu.x[0]) }
        }
        // Default NSObject description. Use only the guest object address.
        return "<\(kind): 0x\(String(UInt(bitPattern:id),radix:16))>"
    }

    // Only look up archive entries indexed by Library.resources. Directory
    // components are relative to this particular bundle in the guest.
    private func bundleResource(_ bundle:Int,name:String,ext:String,directory:String) throws -> String? {
        func component(_ value:String) -> Bool {
            !value.isEmpty && value != "." && value != ".." && value.utf8.count <= 255 &&
                !value.contains("/") && !value.contains("\\") && !value.contains("\0")
        }
        guard bundle != 0, let app = info["CFBundleExecutable"] as? String, component(app),
              component(name), ext.isEmpty || component(ext), directory.utf8.count <= 512 else { return nil }
        let leaf = ext.isEmpty ? name : name+"."+ext
        guard component(leaf) else { return nil }
        let root = "/App/"+app+".app/", prefix:String
        if bundle == mainBundle { prefix = "" }
        else {
            guard collection.bundleInfo[bundle] != nil, let path = collection.filePaths[bundle],
                  path.hasPrefix(root) else { return nil }
            prefix = String(path.dropFirst(root.count))
            guard component(prefix), prefix.hasSuffix(".bundle") else { return nil }
        }
        let dirs = directory.isEmpty ? [] : directory.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard dirs.count <= 8, dirs.allSatisfy(component) else { return nil }
        let relative = (dirs+[leaf]).joined(separator:"/")
        guard relative.utf8.count <= 512 else { return nil }
        let path = root+(prefix.isEmpty ? "" : prefix+"/")+relative
        if prefix.isEmpty, dirs.isEmpty, leaf.hasSuffix(".momd") {
            if collection.modelFiles[path] == nil {
                guard let model = GuestModel(leaf,resources:collection.bundles) else { return nil }
                collection.modelFiles[path] = model
            }
        } else if prefix.isEmpty, dirs.isEmpty, leaf.hasSuffix(".bundle") {
            guard collection.bundles[leaf] != nil else { return nil }
        } else {
            let key = prefix.isEmpty || relative != "Info.plist" ? prefix+"/"+relative : prefix
            guard let bytes = collection.bundles[key], collection.storeFile(bytes,at:path) else { return nil }
        }
        return path
    }
}

// The guest's two-word Data layout is independent of host Foundation.
// Only guest offsets and handles can appear in the returned registers.
extension UIKitGuest {
    func swiftDataWords(_ object:Int) throws -> (Int,Int) {
        let empty = (0,-1 << 62)
        if object == 0 { return empty }
        guard let bytes = collection.data[object],
              objects[object] == "NSData" || objects[object] == "NSMutableData" else {
            throw Stop("Swift Data に変換できないオブジェクト")
        }
        let count = bytes.count
        if count == 0 { return empty }
        guard count <= 4<<20, count <= cpu.remainingTransfer else { throw Stop("Swift Data 転送上限") }
        let live = objects[object] == "NSMutableData" ? attributes[object]?["bytes"] : nil
        func byte(_ i:Int) throws -> Int {
            if let live { return try cpu.read(live &+ i,1) }
            return Int(bytes[bytes.startIndex+i])
        }
        if count <= 14 {
            var lo = 0, hi = count << 48
            for i in 0..<count {
                let bits = try byte(i) << ((i & 7)*8)
                if i < 8 { lo |= bits } else { hi |= bits }
            }
            cpu.remainingTransfer -= count
            return (lo,hi)
        }
        // Snapshot mutable bytes as of the bridge, including direct writes.
        let storage = try make("Swift.DataStorage")
        let address = try cpu.reserve(count)
        if live != nil {
            for i in 0..<count { try cpu.write(address+i,byte(i),1) }
        } else {
            let start = address-cpu.heapBase
            cpu.heap.replaceSubrange(start..<start+count,with:bytes)
        }
        cpu.remainingTransfer -= count
        try cpu.write(storage+16,address,8)
        try cpu.write(storage+24,count,8)
        try cpu.write(storage+32,count,8)
        attributes[storage] = ["dataBase":address,"dataSize":count]
        return (count << 32,storage | (1 << 62))
    }

    func dataObject(from low:Int,high:Int) throws -> Int {
        var data = Data()
        switch (high >> 62) & 3 {
        case 3:
            guard low == 0, high == (-1 << 62) else { throw Stop("不正な空の Swift Data") }
        case 0:
            let length = (high >> 48) & 255
            guard length <= 14, length <= cpu.remainingTransfer else { throw Stop("Swift Data インライン上限") }
            for i in 0..<length {
                data.append(UInt8(truncatingIfNeeded:(i < 8 ? low : high) >> ((i & 7)*8)))
            }
        case 1:
            let storage = high & ((1 << 62)-1)
            let from = low & 0xffffffff, end = low >> 32
            guard objects[storage] == "Swift.DataStorage",
                  let base = attributes[storage]?["dataBase"], let size = attributes[storage]?["dataSize"],
                  from <= end, end <= size, end-from <= cpu.remainingTransfer,
                  cpu.allocationSize(base) >= size, try cpu.read(storage+16,8) == base,
                  try cpu.read(storage+24,8) == size, try cpu.read(storage+40,8) == 0 else {
                throw Stop("Swift Data の範囲または格納先が不正です")
            }
            data.reserveCapacity(end-from)
            for i in from..<end { data.append(UInt8(try cpu.read(base+i,1))) }
        default: throw Stop("未対応の Swift Data 大容量スライス")
        }
        let result = try make("NSData")
        cpu.remainingTransfer -= data.count
        collection.data[result] = data
        return result
    }
}
