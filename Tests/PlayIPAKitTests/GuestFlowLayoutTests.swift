import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestFlowLayoutTests: XCTestCase {
    func testSupplementaryKindsBehaveAsImportedStrings() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        g.image.imports[4104] = "_UICollectionElementKindSectionHeader"
        g.image.imports[4112] = "_UICollectionElementKindSectionFooter"
        let header = try g.make("NSString")
        g.stringValues[header] = "UICollectionElementKindSectionHeader"
        XCTAssertEqual(try send(g,4104,"isEqualToString:",header),1)
        XCTAssertEqual(try send(g,4112,"isEqualToString:",header),0)
        XCTAssertEqual(try send(g,4112,"isEqualToString:",4112),1)
    }

    @discardableResult
    private func send(_ g:UIKitGuest,_ id:Int,_ selector:String,_ arg:Int = 0) throws -> Int {
        g.cpu.x[0] = id
        g.cpu.x[2] = arg
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func layout(_ g:UIKitGuest) throws -> Int {
        let id = try g.make("UICollectionViewFlowLayout")
        return try send(g,id,"init")
    }

    private func set(_ g:UIKitGuest,_ id:Int,_ selector:String,_ values:[Double]) throws {
        for (i,value) in values.enumerated() {
            g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern)
        }
        try send(g,id,selector)
    }

    private func read(_ g:UIKitGuest,_ id:Int,_ selector:String,_ count:Int) throws -> [Double] {
        // Poison the result registers so a no-op getter cannot pass by accident.
        for i in 0..<4 { g.cpu.fp[i] = Int(truncatingIfNeeded:Double.nan.bitPattern) }
        try send(g,id,selector)
        return g.cpu.fp.prefix(count).map { Double(bitPattern:UInt64(truncatingIfNeeded:$0)) }
    }

    func testFlowLayoutInsetsAndSizesKeepDistinctRegisterValues() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let id = try layout(g)
        let insets = [2.5,-7.25,11.75,19.5] // top, left, bottom, right
        try set(g,id,"setSectionInset:",insets)
        try set(g,id,"setItemSize:",[80.5,41.75])
        try set(g,id,"setEstimatedItemSize:",[-1,-1])
        try set(g,id,"setHeaderReferenceSize:",[301,25.5])
        try set(g,id,"setFooterReferenceSize:",[209.25,33])
        XCTAssertEqual(try read(g,id,"sectionInset",4),insets)
        XCTAssertEqual(try read(g,id,"itemSize",2),[80.5,41.75])
        XCTAssertEqual(try read(g,id,"estimatedItemSize",2),[-1,-1])
        XCTAssertEqual(try read(g,id,"headerReferenceSize",2),[301,25.5])
        XCTAssertEqual(try read(g,id,"footerReferenceSize",2),[209.25,33])
    }

    func testFlowLayoutSpacingDirectionAndPinningArePerInstance() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try layout(g), b = try layout(g)
        XCTAssertTrue(a != b)
        try set(g,a,"setMinimumLineSpacing:",[6.25])
        try set(g,a,"setMinimumInteritemSpacing:",[4.75])
        try send(g,a,"setScrollDirection:",1)
        try send(g,a,"setSectionHeadersPinToVisibleBounds:",0)
        try set(g,b,"setMinimumLineSpacing:",[9])
        try set(g,b,"setMinimumInteritemSpacing:",[12.5])
        try send(g,b,"setScrollDirection:",0)
        try send(g,b,"setSectionHeadersPinToVisibleBounds:",1)
        XCTAssertEqual(try read(g,a,"minimumLineSpacing",1),[6.25])
        XCTAssertEqual(try read(g,a,"minimumInteritemSpacing",1),[4.75])
        XCTAssertEqual(try read(g,b,"minimumLineSpacing",1),[9])
        XCTAssertEqual(try read(g,b,"minimumInteritemSpacing",1),[12.5])
        XCTAssertEqual(try send(g,a,"scrollDirection"),1)
        XCTAssertEqual(try send(g,a,"sectionHeadersPinToVisibleBounds"),0)
        XCTAssertEqual(try send(g,b,"scrollDirection"),0)
        XCTAssertEqual(try send(g,b,"sectionHeadersPinToVisibleBounds"),1)
    }

    func testFlowLayoutOwnsDecorationRegistrationsAndMovesBetweenCollections() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try layout(g), b = try layout(g)
        XCTAssertEqual(try read(g,a,"itemSize",2),[50,50])
        XCTAssertEqual(try read(g,a,"minimumLineSpacing",1),[10])
        let kind = try g.make("NSString")
        g.stringValues[kind] = "Rule"
        g.image.imports[4096] = "_OBJC_CLASS_$_UICollectionReusableView"
        g.cpu.x[3] = kind
        try send(g,a,"registerClass:forDecorationViewOfKind:",4096)
        XCTAssertEqual(g.attributes[a]?["decoration:Rule"],4096)
        XCTAssertNil(g.attributes[b]?["decoration:Rule"])
        try send(g,a,"registerClass:forDecorationViewOfKind:",0)
        XCTAssertNil(g.attributes[a]?["decoration:Rule"])
        let view = try g.make("UICollectionView"), other = try g.make("UICollectionView")
        for i in 0..<4 { g.cpu.fp[i] = Int(Double(i+1).bitPattern) }
        XCTAssertEqual(try send(g,view,"initWithFrame:collectionViewLayout:",a),view)
        XCTAssertEqual(g.viewFrames[view],[1,2,3,4])
        XCTAssertEqual(try send(g,a,"collectionView"),view)
        XCTAssertThrowsError(try send(g,other,"setCollectionViewLayout:",a))
        try send(g,view,"setCollectionViewLayout:",b)
        XCTAssertEqual(try send(g,a,"collectionView"),0)
        XCTAssertEqual(try send(g,view,"collectionViewLayout"),b)
        try send(g,other,"setCollectionViewLayout:",a)
        g.attributes[view]?["layoutDirty"] = 0
        try set(g,b,"setItemSize:",[80,30])
        XCTAssertEqual(g.attributes[view]?["layoutDirty"],1)
        try send(g,view,"setDataSource:",kind)
        XCTAssertEqual(try send(g,view,"dataSource"),kind)
        XCTAssertEqual(try send(g,view,"delegate"),0)
    }

    func testCollectionPanIsAttachedOnceAndInsetUsesFourRegisters() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let view = try g.make("UICollectionView")
        let pan = try send(g,view,"panGestureRecognizer")
        XCTAssertEqual(g.type(pan),"UIPanGestureRecognizer")
        XCTAssertEqual(try send(g,view,"panGestureRecognizer"),pan)
        XCTAssertEqual(try send(g,pan,"view"),view)
        XCTAssertEqual(g.gestures[view] ?? [],[pan])
        try set(g,view,"setContentInset:",[2,15,4,20])
        XCTAssertEqual(try read(g,view,"contentInset",4),[2,15,4,20])
        try send(g,view,"setScrollEnabled:",0)
        XCTAssertEqual(try send(g,view,"isScrollEnabled"),0)
    }

    func testCollectionViewSettingsAndReuseIdentifiersStayLocal() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let a = try g.make("UICollectionView"), b = try g.make("UICollectionView")
        XCTAssertEqual(try send(g,a,"isPrefetchingEnabled"),1)
        try send(g,a,"setPrefetchingEnabled:",0)
        XCTAssertEqual(try send(g,a,"isPrefetchingEnabled"),0)
        XCTAssertEqual(try send(g,b,"isPrefetchingEnabled"),1)
        try send(g,a,"setDragInteractionEnabled:",0)
        XCTAssertEqual(try send(g,a,"dragInteractionEnabled"),0)
        XCTAssertEqual(try send(g,b,"dragInteractionEnabled"),1)
        let name = try g.make("NSString")
        g.stringValues[name] = "Row"
        g.image.imports[4096] = "_OBJC_CLASS_$_UICollectionViewCell"
        g.cpu.x[3] = name
        try send(g,a,"registerClass:forCellWithReuseIdentifier:",4096)
        XCTAssertEqual(g.attributes[a]?["reuse:0:Row"],4096)
        XCTAssertNil(g.attributes[b]?["reuse:0:Row"])
        try send(g,a,"registerClass:forCellWithReuseIdentifier:",0)
        XCTAssertNil(g.attributes[a]?["reuse:0:Row"])
    }

    func testFlowLayoutRejectsNonfiniteValuesWithoutPartialChanges() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let id = try layout(g)
        try set(g,id,"setSectionInset:",[1,2,3,4])
        try set(g,id,"setItemSize:",[5,6])
        try set(g,id,"setMinimumLineSpacing:",[7.5])
        XCTAssertThrowsError(try set(g,id,"setSectionInset:",[10,20,30,.nan]))
        XCTAssertThrowsError(try set(g,id,"setItemSize:",[21,.infinity]))
        XCTAssertThrowsError(try set(g,id,"setMinimumLineSpacing:",[-.infinity]))
        XCTAssertThrowsError(try send(g,id,"setScrollDirection:",2))
        XCTAssertEqual(try read(g,id,"sectionInset",4),[1,2,3,4])
        XCTAssertEqual(try read(g,id,"itemSize",2),[5,6])
        XCTAssertEqual(try read(g,id,"minimumLineSpacing",1),[7.5])
    }
}
