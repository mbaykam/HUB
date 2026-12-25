import Foundation
import XCTest
@testable import HubNative

final class HubGLBTests: XCTestCase {
    /// One triangle (three float positions, uint16 indices) in a GLB.
    private func glb(indices: [UInt16] = [0, 1, 2], node: [String: Any] = ["mesh": 0, "translation": [10, 0, 0]],
                     withNormals: Bool = false, material: Bool = true) throws -> Data {
        var bin = Data()
        for value: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] { withUnsafeBytes(of: value.bitPattern.littleEndian) { bin.append(contentsOf: $0) } }
        let indexOffset = bin.count
        for value in indices { withUnsafeBytes(of: value.littleEndian) { bin.append(contentsOf: $0) } }
        while bin.count % 4 != 0 { bin.append(0) }
        let normalOffset = bin.count
        if withNormals {
            for value: Float in [0, 0, 1, 0, 0, 1, 0, 0, 1] { withUnsafeBytes(of: value.bitPattern.littleEndian) { bin.append(contentsOf: $0) } }
        }
        var attributes: [String: Any] = ["POSITION": 0]
        var accessors: [[String: Any]] = [
            ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
            ["bufferView": 1, "componentType": 5123, "count": indices.count, "type": "SCALAR"]
        ]
        var views: [[String: Any]] = [
            ["buffer": 0, "byteOffset": 0, "byteLength": 36],
            ["buffer": 0, "byteOffset": indexOffset, "byteLength": indices.count * 2]
        ]
        if withNormals {
            attributes["NORMAL"] = 2
            accessors.append(["bufferView": 2, "componentType": 5126, "count": 3, "type": "VEC3"])
            views.append(["buffer": 0, "byteOffset": normalOffset, "byteLength": 36])
        }
        var primitive: [String: Any] = ["attributes": attributes, "indices": 1]
        if material { primitive["material"] = 0 }
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [node],
            "meshes": [["primitives": [primitive]]], "accessors": accessors, "bufferViews": views,
            "buffers": [["byteLength": bin.count]],
            "materials": [["pbrMetallicRoughness": ["baseColorFactor": [0.5, 0.25, 1, 1]]]]
        ]
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        var out = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        u32(0x4654_6C67); u32(2); u32(UInt32(12 + 8 + text.count + 8 + bin.count))
        u32(UInt32(text.count)); u32(0x4E4F_534A); out.append(text)
        u32(UInt32(bin.count)); u32(0x004E_4942); out.append(bin)
        return out
    }

    func testReadsTrianglePlacedByItsNode() throws {
        let meshes = try HubGLB.meshes(glb())
        XCTAssertEqual(meshes.count, 1)
        XCTAssertEqual(meshes[0].positions, [10, 0, 0, 11, 0, 0, 10, 1, 0])
        XCTAssertEqual(meshes[0].indices, [0, 1, 2])
        XCTAssertEqual(meshes[0].color, [0.5, 0.25, 1, 1])
        // No normals in the file: they are computed from the triangle (facing +z).
        XCTAssertEqual(Array(meshes[0].normals.prefix(3)), [0, 0, 1])
    }

    func testKeepsNormalsFromTheFileAndScalesThePlacement() throws {
        let meshes = try HubGLB.meshes(glb(node: ["mesh": 0, "scale": [2, 2, 2]], withNormals: true, material: false))
        XCTAssertEqual(meshes[0].positions, [0, 0, 0, 2, 0, 0, 0, 2, 0])
        XCTAssertEqual(Array(meshes[0].normals.prefix(3)), [0, 0, 1])
        XCTAssertNil(meshes[0].color)
    }

    func testMirroredNodeFlipsTrianglesBack() throws {
        let meshes = try HubGLB.meshes(glb(node: ["mesh": 0, "scale": [-1, 1, 1]]))
        XCTAssertEqual(meshes[0].indices, [0, 2, 1])
    }

    func testChildNodesInheritTheParentPlacement() throws {
        var data = try glb()
        // Same file, but the mesh hangs under a translated parent.
        let parent: [String: Any] = ["children": [1], "translation": [0, 5, 0]]
        let child: [String: Any] = ["mesh": 0]
        data = try rewrite(data) { json in json["nodes"] = [parent, child] }
        XCTAssertEqual(try HubGLB.meshes(data)[0].positions, [0, 5, 0, 1, 5, 0, 0, 6, 0])
    }

    func testReadsPartNamesAndEdgeLines() throws {
        let data = try rewrite(glb(node: ["mesh": 0, "name": "Lid", "translation": [10, 0, 0]])) { json in
            let triangle = (json["meshes"] as? [[String: Any]])?.first?["primitives"] as? [[String: Any]] ?? []
            json["meshes"] = [["primitives": triangle + [["attributes": ["POSITION": 0], "mode": 1]]]]
        }
        let drawing = try HubGLB.drawing(data)
        XCTAssertEqual(drawing.meshes.map(\.name), ["Lid"])
        // Three points give one whole line; the point left over is dropped.
        XCTAssertEqual(drawing.lines, [HubGLBLines(positions: [10, 0, 0, 11, 0, 0], name: "Lid")])
        XCTAssertEqual(try HubGLB.meshes(data).count, 1)
    }

    func testRejectsFilesThatAreNotGLBOrPointOutsideTheMesh() throws {
        XCTAssertThrowsError(try HubGLB.meshes(Data("{\"asset\":{}}".utf8))) { XCTAssertEqual($0 as? HubGLBError, .notGLB) }
        XCTAssertThrowsError(try HubGLB.meshes(glb(indices: [0, 1, 7])))
        var truncated = try glb()
        truncated.removeLast(20)
        XCTAssertThrowsError(try HubGLB.meshes(truncated))
    }

    private func rewrite(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
        let bytes = [UInt8](data)
        let jsonLength = Int(HubGLB.u32(bytes, 12))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes[20..<20 + jsonLength])) as? [String: Any])
        change(&json)
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        let bin = Data(bytes[(20 + jsonLength)...])
        var out = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        u32(0x4654_6C67); u32(2); u32(UInt32(12 + 8 + text.count + bin.count))
        u32(UInt32(text.count)); u32(0x4E4F_534A); out.append(text); out.append(bin)
        return out
    }
}
