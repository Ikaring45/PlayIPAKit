import XCTest
@testable import PlayIPAKit

final class LayoutTests: XCTestCase {
    func testReflow() throws {
        let layout = ConstraintLayout(root:0,children:[1,2],rules:[
            .init(first:1,attribute:9,second:0,other:9),
            .init(first:1,attribute:7,second:0,other:7,multiplier:0.5),
            .init(first:1,attribute:10,second:0,other:10,constant:-64),
            .init(first:1,attribute:8,second:nil,other:0,constant:48),
            .init(first:2,attribute:5,second:0,other:5,constant:32),
            .init(first:0,attribute:6,second:2,other:6,constant:32),
            .init(first:2,attribute:3,second:1,other:4,constant:24),
            .init(first:2,attribute:8,second:nil,other:0,constant:58)
        ])
        for (w,h) in [(390.0,844.0),(768.0,1024.0),(844.0,390.0)] {
            let f = try layout.solve(width:w,height:h,frames:[[0,0,0,0],[0,0,0,0]])
            XCTAssertEqual(f[0],[w/4,h/2-88,w/2,48])
            XCTAssertEqual(f[1],[32,h/2-16,w-64,58])
        }
    }
    func testRejectConflict() {
        let layout = ConstraintLayout(root:0,children:[1],rules:[
            .init(first:1,attribute:7,second:nil,other:0,constant:100),
            .init(first:1,attribute:7,second:nil,other:0,constant:200)
        ])
        XCTAssertThrowsError(try layout.solve(width:390,height:844,frames:[[0,0,0,0]]))
    }
}
