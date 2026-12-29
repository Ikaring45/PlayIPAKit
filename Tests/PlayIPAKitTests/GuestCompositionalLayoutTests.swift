import Foundation
import XCTest
@testable import PlayIPAKit

final class GuestCompositionalLayoutTests: XCTestCase {
    private func send(_ g:UIKitGuest,_ receiver:Int,_ selector:String,
                      _ first:Int = 0,_ second:Int = 0) throws -> Int {
        g.cpu.x[0] = receiver
        g.cpu.x[2] = first
        g.cpu.x[3] = second
        try g.dispatch("_objc_msgSend$"+selector)
        return g.cpu.x[0]
    }

    private func layout(_ g:UIKitGuest,fraction:Double,estimate:Double,groupFraction:Double = 1) throws -> Int {
        let dimension = 4096, size = 4104, item = 4112, group = 4120, section = 4128
        g.image.imports[dimension] = "_OBJC_CLASS_$_NSCollectionLayoutDimension"
        g.image.imports[size] = "_OBJC_CLASS_$_NSCollectionLayoutSize"
        g.image.imports[item] = "_OBJC_CLASS_$_NSCollectionLayoutItem"
        g.image.imports[group] = "_OBJC_CLASS_$_NSCollectionLayoutGroup"
        g.image.imports[section] = "_OBJC_CLASS_$_NSCollectionLayoutSection"
        func length(_ selector:String,_ value:Double) throws -> Int {
            g.cpu.fp[0] = Int(truncatingIfNeeded:value.bitPattern)
            return try send(g,dimension,selector)
        }
        let outer = try length("fractionalWidthDimension:",groupFraction)
        let inner = try length("fractionalWidthDimension:",fraction)
        let height = try length("estimatedDimension:",estimate)
        let itemSize = try send(g,size,"sizeWithWidthDimension:heightDimension:",inner,height)
        let groupSize = try send(g,size,"sizeWithWidthDimension:heightDimension:",outer,height)
        let child = try send(g,item,"itemWithLayoutSize:",itemSize)
        let items = try g.modelList([child])
        let column = try send(g,group,"verticalGroupWithLayoutSize:subitems:",groupSize,items)
        let body = try send(g,section,"sectionWithGroup:",column)
        let layout = try g.make("UICollectionViewCompositionalLayout")
        return try send(g,layout,"initWithSection:",body)
    }

    func testSingleItemVerticalGroupResolvesAgainstCurrentWidth() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let full = try layout(g,fraction:1,estimate:52.5)
        let partial = try layout(g,fraction:0.75,estimate:33,groupFraction:0.5)
        for width in [320.0,640.0] {
            let row = try XCTUnwrap(g.compositionalItemSize(full,width:width,height:800))
            XCTAssertEqual(row.width,width)
            XCTAssertEqual(row.height,52.5)
            let smaller = try XCTUnwrap(g.compositionalItemSize(partial,width:width,height:400))
            XCTAssertEqual(smaller.width,width*0.5*0.75)
            XCTAssertEqual(smaller.height,33)
        }
    }

    func testInvalidDimensionsAreRejected() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        XCTAssertThrowsError(try layout(g,fraction:0,estimate:48))
        XCTAssertThrowsError(try layout(g,fraction:1,estimate:.nan))
    }

    func testCollectionViewAcceptsCompositionalLayoutAndReleasesItOnReplacement() throws {
        let g = try UIKitGuest(MachImage(Data(count:32)))
        let original = try layout(g,fraction:1,estimate:48)
        let view = try g.make("UICollectionView"), other = try g.make("UICollectionView")
        let frame = [8.0,12,288,550]
        for (i,value) in frame.enumerated() { g.cpu.fp[i] = Int(truncatingIfNeeded:value.bitPattern) }
        XCTAssertEqual(try send(g,view,"initWithFrame:collectionViewLayout:",original),view)
        XCTAssertEqual(g.viewFrames[view],frame)
        XCTAssertEqual(try send(g,view,"collectionViewLayout"),original)
        XCTAssertEqual(g.attributes[original]?["collectionView"],view)
        XCTAssertThrowsError(try send(g,other,"setCollectionViewLayout:",original))
        let flow = try g.make("UICollectionViewFlowLayout")
        _ = try send(g,view,"setCollectionViewLayout:",flow)
        XCTAssertEqual(try send(g,view,"collectionViewLayout"),flow)
        XCTAssertNil(g.attributes[original]?["collectionView"])
        XCTAssertNil(try g.compositionalItemSize(flow,width:288,height:550))
    }
}
