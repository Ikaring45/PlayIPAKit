import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestManagedDataTests: XCTestCase {
    // Integer references stand in for UIDs in this synthetic keyed archive.
    private func resources(rankType:Int = 300) throws -> [String:Data] {
        let index:[String:Any] = [
            "NSManagedObjectModel_CurrentVersionName":"Demo1",
            "NSManagedObjectModel_VersionHashes":["Demo1":["Note":Data(repeating:17,count:32)]]
        ]
        let objects:[Any] = [
            "$null",["NSEntities":2],["NS.keys":[3],"NS.objects":[4]],"Note",
            ["NSEntityName":3,"NSClassNameForEntity":5,"NSProperties":6],"Sample.Note",
            ["NS.keys":[7,8],"NS.objects":[9,10]],"title","rank",
            ["NSPropertyName":7,"NSAttributeType":700,"NSIsOptional":true] as [String:Any],
            ["NSPropertyName":8,"NSAttributeType":rankType,"NSIsOptional":true] as [String:Any],
            ["$classname":"NSManagedObjectModel"],["$classname":"NSEntityDescription"]
        ]
        let model:[String:Any] = ["$archiver":"NSKeyedArchiver","$top":["root":1],"$objects":objects]
        return [
            "/Demo.momd/VersionInfo.plist":try PropertyListSerialization.data(fromPropertyList:index,format:.binary,options:0),
            "/Demo.momd/Demo1.mom":try PropertyListSerialization.data(fromPropertyList:model,format:.binary,options:0)
        ]
    }

    func testIntegerReferenceSchemaPreservesFieldTypesAndOptionality() throws {
        let model = try XCTUnwrap(GuestModel("Demo.momd",resources:resources()))
        let schema = try model.schema()
        XCTAssertEqual(schema.count,1)
        let note = try XCTUnwrap(schema["Note"])
        XCTAssertEqual(note.className,"Sample.Note")
        XCTAssertEqual(note.fields.count,2)
        XCTAssertEqual(note.fields["title"]?.type,700)
        XCTAssertEqual(note.fields["rank"]?.type,300)
        XCTAssertEqual(note.fields["title"]?.optional,true)
        XCTAssertEqual(note.fields["rank"]?.optional,true)
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,_ args:Int...,kind:String? = nil) throws -> Int {
        let cpu = g.cpu
        cpu.x[0] = receiver
        for i in 0..<5 { cpu.x[2+i] = i < args.count ? args[i] : 0 }
        XCTAssertTrue(try g.foundation(selector,receiver,kind ?? g.type(receiver),cpu.x[2]))
        return cpu.x[0]
    }

    private func setupStore(rankType:Int = 300) throws -> (UIKitGuest,Int,Int) {
        let g = try UIKitGuest(MachImage(Data(count:32)),info:["CFBundleExecutable":"Sample"])
        g.collection.bundles = try resources(rankType:rankType)
        let bundle = try send(g,0,"mainBundle",kind:"NSBundle")
        let url = try send(g,bundle,"URLForResource:withExtension:",g.modelText("Demo"),g.modelText("momd"))
        let model = try send(g,g.make("NSManagedObjectModel"),"initWithContentsOfURL:",url)
        XCTAssertNotEqual(model,0)
        let coordinator = try send(g,g.make("NSPersistentStoreCoordinator"),"initWithManagedObjectModel:",model)
        let store = try attach(g,coordinator,readOnly:false)
        return (g,coordinator,store)
    }

    private func attach(_ g:UIKitGuest,_ coordinator:Int,readOnly:Bool) throws -> Int {
        let url = try send(g,0,"fileURLWithPath:",g.modelText("/App/Library/Demo.sqlite"),kind:"NSURL")
        var options = 0
        if readOnly {
            options = try g.make("NSMutableDictionary")
            let yes = try send(g,0,"numberWithBool:",1,kind:"NSNumber")
            try send(g,options,"setObject:forKey:",yes,g.modelText("NSReadOnlyPersistentStoreOption"))
        }
        let error = try g.cpu.reserve(8)
        let store = try send(g,coordinator,"addPersistentStoreWithType:configuration:URL:options:error:",
                             g.modelText("SQLite"),0,url,options,error)
        XCTAssertNotEqual(store,0)
        XCTAssertEqual(try g.cpu.read(error,8),0)
        XCTAssertEqual(try send(g,store,"isReadOnly"),readOnly ? 1 : 0)
        XCTAssertEqual(try send(g,coordinator,"persistentStoreForURL:",url),store)
        return store
    }

    private func context(_ g:UIKitGuest,_ coordinator:Int) throws -> Int {
        let ref = try send(g,g.make("NSManagedObjectContext"),"initWithConcurrencyType:",2)
        try send(g,ref,"setPersistentStoreCoordinator:",coordinator)
        return ref
    }

    private func insert(_ g:UIKitGuest,_ context:Int,_ title:String,_ rank:Int) throws -> Int {
        let ref = try send(g,0,"insertNewObjectForEntityForName:inManagedObjectContext:",
                           g.modelText("Note"),context,kind:"NSEntityDescription")
        try send(g,ref,"setValue:forKey:",g.modelText(title),g.modelText("title"))
        let number = try send(g,0,"numberWithLongLong:",rank,kind:"NSNumber")
        try send(g,ref,"setRank:",number)
        return ref
    }

    private func request(_ g:UIKitGuest) throws -> Int {
        try send(g,0,"fetchRequestWithEntityName:",g.modelText("Note"),kind:"NSFetchRequest")
    }

    private func fetch(_ g:UIKitGuest,_ context:Int,_ request:Int) throws -> [Int] {
        let result = try send(g,context,"executeFetchRequest:error:",request,0)
        return try XCTUnwrap(g.collection.arrays[result])
    }

    func testGuestManagedInsertEditRollbackUpdateAndDeleteAcrossContexts() throws {
        let (g,coordinator,_) = try setupStore()
        let writer = try context(g,coordinator), query = try request(g)
        let original = try insert(g,writer,"初稿",0x100000015)
        XCTAssertEqual(try send(g,original,"isInserted"),1)
        XCTAssertEqual(try fetch(g,context(g,coordinator),query),[])
        XCTAssertEqual(try send(g,writer,"save:",0),1)
        XCTAssertEqual(try send(g,writer,"hasChanges"),0)
        let editor = try context(g,coordinator)
        let note = try XCTUnwrap(fetch(g,editor,query).first)
        XCTAssertNotEqual(note,original)
        XCTAssertEqual(try fetch(g,editor,query),[note])
        XCTAssertEqual(try send(g,note,"managedObjectContext"),editor)
        let rank = try send(g,note,"valueForKey:",g.modelText("rank"))
        XCTAssertEqual(try send(g,rank,"longLongValue"),0x100000015)
        try send(g,note,"setTitle:",g.modelText("未保存"))
        XCTAssertEqual(try send(g,note,"isUpdated"),1)
        try send(g,editor,"rollback")
        XCTAssertEqual(try g.text(send(g,note,"title")),"初稿")
        XCTAssertEqual(try send(g,editor,"hasChanges"),0)
        try send(g,note,"setTitle:",g.modelText("改訂"))
        XCTAssertEqual(try send(g,editor,"save:",0),1)
        let reader = try context(g,coordinator)
        let updated = try XCTUnwrap(fetch(g,reader,query).first)
        XCTAssertEqual(try g.text(send(g,updated,"title")),"改訂")
        try send(g,reader,"deleteObject:",updated)
        XCTAssertEqual(try send(g,updated,"isDeleted"),1)
        XCTAssertEqual(try send(g,reader,"save:",0),1)
        XCTAssertEqual(try fetch(g,context(g,coordinator),query),[])
    }

    func testGuestManagedReadOnlyReattachKeepsSavedValuesAndReportsWriteError() throws {
        let (g,coordinator,store) = try setupStore()
        let writer = try context(g,coordinator)
        _ = try insert(g,writer,"saved",25)
        XCTAssertEqual(try send(g,writer,"save:",0),1)
        XCTAssertEqual(try send(g,coordinator,"removePersistentStore:error:",store,0),1)
        _ = try attach(g,coordinator,readOnly:true)
        let reader = try context(g,coordinator), query = try request(g)
        let note = try XCTUnwrap(fetch(g,reader,query).first)
        XCTAssertEqual(try g.text(send(g,note,"title")),"saved")
        try send(g,note,"setTitle:",g.modelText("blocked"))
        let slot = try g.cpu.reserve(8)
        XCTAssertEqual(try send(g,reader,"save:",slot),0)
        let error = try g.cpu.read(slot,8)
        XCTAssertEqual(g.type(error),"NSError")
        XCTAssertEqual(try send(g,error,"code"),134030)
        XCTAssertEqual(try g.text(send(g,error,"domain")),"NSCocoaErrorDomain")
        XCTAssertEqual(try send(g,reader,"hasChanges"),1)
        let unchanged = try XCTUnwrap(fetch(g,context(g,coordinator),query).first)
        XCTAssertEqual(try g.text(send(g,unchanged,"title")),"saved")
    }

    func testGuestManagedFetchAppliesPredicateBeforeOffsetAndLimit() throws {
        let (g,coordinator,_) = try setupStore()
        let writer = try context(g,coordinator)
        for rank in 0..<5 { _ = try insert(g,writer,"row-\(rank)",rank) }
        XCTAssertEqual(try send(g,writer,"save:",0),1)
        let reader = try context(g,coordinator), query = try request(g)
        XCTAssertEqual(try send(g,reader,"countForFetchRequest:error:",query,0),5)
        let threshold = try send(g,0,"numberWithInt:",2,kind:"NSNumber")
        let predicate = try g.make("NSPredicate")
        g.collection.predicates[predicate] = .init(key:"rank",operation:">=",reference:threshold)
        try send(g,query,"setPredicate:",predicate)
        let matches = try fetch(g,reader,query)
        XCTAssertEqual(try matches.map { try g.text(send(g,$0,"title")) },["row-2","row-3","row-4"])
        try send(g,query,"setFetchOffset:",1)
        try send(g,query,"setFetchLimit:",1)
        let page = try fetch(g,reader,query)
        XCTAssertEqual(try page.map { try g.text(send(g,$0,"title")) },["row-3"])
        try send(g,query,"setFetchOffset:",3)
        XCTAssertEqual(try fetch(g,reader,query),[])
    }

    private func real(_ g:UIKitGuest,_ value:Double) throws -> Int {
        g.cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
        return try send(g,0,"numberWithDouble:",kind:"NSNumber")
    }

    func testManagedFetchPreservesFractionalSortAndPredicateAfterSave() throws {
        let (g,coordinator,_) = try setupStore(rankType:500)
        let writer = try context(g,coordinator)
        for (title,rank) in [("high",1.8),("low",1.2)] {
            let row = try insert(g,writer,title,0)
            try send(g,row,"setRank:",real(g,rank))
        }
        XCTAssertEqual(try send(g,writer,"save:",0),1)
        let reader = try context(g,coordinator), query = try request(g)
        let sort = try send(g,0,"sortDescriptorWithKey:ascending:",g.modelText("rank"),1,kind:"NSSortDescriptor")
        try send(g,query,"setSortDescriptors:",g.modelList([sort]))
        let ordered = try fetch(g,reader,query)
        XCTAssertEqual(try ordered.map { try g.text(send(g,$0,"title")) },["low","high"])
        let predicate = try g.make("NSPredicate")
        g.collection.predicates[predicate] = .init(key:"rank",operation:">",reference:try real(g,1.5))
        try send(g,query,"setPredicate:",predicate)
        let filtered = try fetch(g,reader,query)
        XCTAssertEqual(try filtered.map { try g.text(send(g,$0,"title")) },["high"])
    }

    func testMixedRealAndIntegerComparisonsPreservePrecisionAndSign() throws {
        let (g,_,_) = try setupStore()
        let boundary = 1 << 53
        let a = try send(g,0,"numberWithLongLong:",boundary,kind:"NSNumber")
        let b = try send(g,0,"numberWithLongLong:",boundary+1,kind:"NSNumber")
        let x = try real(g,Double(boundary))
        XCTAssertTrue(try g.compareGuest(a,.init(key:nil,operation:"<",reference:b)))
        XCTAssertTrue(try g.compareGuest(a,.init(key:nil,operation:"==",reference:x)))
        XCTAssertTrue(try g.compareGuest(b,.init(key:nil,operation:">",reference:x)))
        XCTAssertTrue(try g.compareGuest(x,.init(key:nil,operation:"<",reference:b)))
        let negative = try send(g,0,"numberWithLongLong:",-1,kind:"NSNumber")
        XCTAssertTrue(try g.compareGuest(real(g,-1.25),.init(key:nil,operation:"<",reference:negative)))
        let maximum = try send(g,0,"numberWithLongLong:",Int.max,kind:"NSNumber")
        XCTAssertTrue(try g.compareGuest(real(g,Double(Int.max)),.init(key:nil,operation:">",reference:maximum)))
    }

    func testNonfiniteManagedValuesCannotFallBackToIntegerProjection() throws {
        let (g,coordinator,_) = try setupStore(rankType:500)
        let writer = try context(g,coordinator)
        let row = try insert(g,writer,"invalid",0)
        let value = try real(g,1.5)
        try send(g,row,"setRank:",value)
        for invalid in [Double.nan,Double.infinity,-Double.infinity] {
            g.collection.floating[value] = invalid
            XCTAssertEqual(try send(g,writer,"save:",0),0)
            XCTAssertThrowsError(try g.compareGuest(value,.init(key:nil,operation:"==",reference:value)))
        }
        XCTAssertEqual(try fetch(g,context(g,coordinator),request(g)),[])
    }

    func testChildContextChangesReachIndependentReadersOnlyAfterParentSave() throws {
        let (g,coordinator,_) = try setupStore()
        let parent = try context(g,coordinator), query = try request(g)
        let child = try send(g,g.make("NSManagedObjectContext"),"initWithConcurrencyType:",1)
        try send(g,child,"setParentContext:",parent)
        func storedTitles() throws -> [String] {
            let reader = try context(g,coordinator)
            return try fetch(g,reader,query).map { try g.text(send(g,$0,"title")) }
        }

        let note = try insert(g,child,"draft",42)
        XCTAssertEqual(try fetch(g,parent,query),[])
        XCTAssertEqual(try send(g,child,"save:",0),1)
        XCTAssertEqual(try send(g,child,"hasChanges"),0)
        XCTAssertEqual(try send(g,parent,"hasChanges"),1)
        let pending = try fetch(g,parent,query)
        XCTAssertEqual(pending.count,1)
        let parentNote = try XCTUnwrap(pending.first)
        XCTAssertNotEqual(parentNote,note)
        XCTAssertEqual(try send(g,parentNote,"managedObjectContext"),parent)
        XCTAssertEqual(try g.text(send(g,parentNote,"title")),"draft")
        XCTAssertEqual(try send(g,send(g,parentNote,"rank"),"longLongValue"),42)
        XCTAssertEqual(try storedTitles(),[])
        XCTAssertEqual(try send(g,parent,"save:",0),1)
        XCTAssertEqual(try storedTitles(),["draft"])

        // Reuse the original child object after the parent acquired a store row.
        try send(g,note,"setTitle:",g.modelText("revised"))
        XCTAssertEqual(try g.text(send(g,parentNote,"title")),"draft")
        XCTAssertEqual(try send(g,child,"save:",0),1)
        XCTAssertEqual(try fetch(g,parent,query),[parentNote])
        XCTAssertEqual(try g.text(send(g,parentNote,"title")),"revised")
        XCTAssertEqual(try storedTitles(),["draft"])
        XCTAssertEqual(try send(g,parent,"save:",0),1)
        XCTAssertEqual(try storedTitles(),["revised"])

        try send(g,child,"deleteObject:",note)
        XCTAssertEqual(try send(g,child,"save:",0),1)
        XCTAssertEqual(try fetch(g,parent,query),[])
        XCTAssertEqual(try storedTitles(),["revised"])
        XCTAssertEqual(try send(g,parent,"save:",0),1)
        XCTAssertEqual(try storedTitles(),[])
    }
}
