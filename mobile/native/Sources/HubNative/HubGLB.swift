import Foundation

/// A triangle mesh read from a binary glTF (GLB) file, already placed in the
/// scene: positions and normals are in world space.
public struct HubGLBMesh: Equatable, Sendable {
    public var positions: [Float]
    public var normals: [Float]
    public var indices: [UInt32]
    /// Base color (RGBA) from the material, or nil when it has none.
    public var color: [Float]?
    /// The part this mesh belongs to: the name of its node.
    public var name: String?
}

/// Edges drawn over a part: pairs of points in world space.
public struct HubGLBLines: Equatable, Sendable {
    public var positions: [Float]
    public var name: String?

    public init(positions: [Float], name: String? = nil) { self.positions = positions; self.name = name }
}

public enum HubGLBError: Error, Equatable {
    case notGLB
    case malformed(String)
    case tooLarge
}

/// Reads the geometry of a GLB file (what Blender and the HUB modeling tools
/// export) so the phone can show it without a converter. Textures, skins,
/// animation and compressed meshes are left out; the base color is kept.
public enum HubGLB {
    public static let maxVertices = 4_000_000

    public static func meshes(_ data: Data) throws -> [HubGLBMesh] { try drawing(data).meshes }

    /// The meshes together with the edge lines a 3D build carries.
    public static func drawing(_ data: Data) throws -> (meshes: [HubGLBMesh], lines: [HubGLBLines]) {
        let bytes = [UInt8](data)
        guard bytes.count >= 20, u32(bytes, 0) == 0x4654_6C67 else { throw HubGLBError.notGLB }
        guard u32(bytes, 4) == 2 else { throw HubGLBError.malformed("Only glTF 2 is supported") }
        var json: [String: Any]?
        var bin: ArraySlice<UInt8> = []
        var offset = 12
        let end = min(bytes.count, Int(u32(bytes, 8)))
        while offset + 8 <= end {
            let length = Int(u32(bytes, offset)), type = u32(bytes, offset + 4)
            let start = offset + 8
            guard length >= 0, start + length <= end else { throw HubGLBError.malformed("Chunk past the end") }
            if type == 0x4E4F_534A {
                json = try JSONSerialization.jsonObject(with: Data(bytes[start..<start + length])) as? [String: Any]
            } else if type == 0x004E_4942 && bin.isEmpty {
                bin = bytes[start..<start + length]
            }
            offset = start + ((length + 3) & ~3)
        }
        guard let json else { throw HubGLBError.malformed("No JSON chunk") }
        var reader = Reader(json: json, bin: Array(bin))
        let meshes = try reader.read()
        return (meshes, reader.lines)
    }

    private struct Reader {
        let json: [String: Any]
        let bin: [UInt8]
        var vertexCount = 0
        var lines: [HubGLBLines] = []

        init(json: [String: Any], bin: [UInt8]) {
            self.json = json
            self.bin = bin
        }

        mutating func read() throws -> [HubGLBMesh] {
            let nodes = json["nodes"] as? [[String: Any]] ?? []
            var roots: [Int]
            let scenes = json["scenes"] as? [[String: Any]] ?? []
            let sceneIndex = json["scene"] as? Int ?? 0
            if scenes.indices.contains(sceneIndex), let list = scenes[sceneIndex]["nodes"] as? [Int] {
                roots = list
            } else {
                let children = Set(nodes.flatMap { $0["children"] as? [Int] ?? [] })
                roots = nodes.indices.filter { !children.contains($0) }
            }
            var result: [HubGLBMesh] = []
            var stack: [(Int, [Float], Int)] = roots.map { ($0, identity, 0) }
            while let item = stack.popLast() {
                let (index, parent, depth) = item
                guard nodes.indices.contains(index), depth < 64 else { continue }
                let node = nodes[index]
                let world = multiply(parent, local(node))
                if let mesh = node["mesh"] as? Int { result += try meshes(mesh, world, node["name"] as? String) }
                for child in node["children"] as? [Int] ?? [] { stack.append((child, world, depth + 1)) }
            }
            return result
        }

        private mutating func meshes(_ index: Int, _ world: [Float], _ name: String?) throws -> [HubGLBMesh] {
            guard let list = json["meshes"] as? [[String: Any]], list.indices.contains(index) else { return [] }
            var out: [HubGLBMesh] = []
            for primitive in list[index]["primitives"] as? [[String: Any]] ?? [] {
                let mode = primitive["mode"] as? Int ?? 4
                guard mode == 4 || mode == 1 && primitive["indices"] == nil else { continue }
                if let extensions = primitive["extensions"] as? [String: Any], extensions["KHR_draco_mesh_compression"] != nil { continue }
                guard let attributes = primitive["attributes"] as? [String: Any],
                      let positionAccessor = attributes["POSITION"] as? Int else { continue }
                let local = try floats(positionAccessor, components: 3)
                let count = local.count / 3
                vertexCount += count
                guard vertexCount <= HubGLB.maxVertices else { throw HubGLBError.tooLarge }
                var positions = [Float](repeating: 0, count: local.count)
                for v in 0..<count {
                    let x = local[v * 3], y = local[v * 3 + 1], z = local[v * 3 + 2]
                    for axis in 0..<3 {
                        positions[v * 3 + axis] = world[axis] * x + world[4 + axis] * y + world[8 + axis] * z + world[12 + axis]
                    }
                }
                if mode == 1 {
                    lines.append(HubGLBLines(positions: Array(positions.prefix(count / 2 * 6)), name: name))
                    continue
                }
                let indices: [UInt32]
                if let indexAccessor = primitive["indices"] as? Int {
                    indices = try integers(indexAccessor)
                    guard indices.allSatisfy({ Int($0) < count }) else { throw HubGLBError.malformed("Index out of range") }
                } else {
                    indices = (0..<UInt32(count)).map { $0 }
                }
                let triangles = Array(indices.prefix(indices.count - indices.count % 3))
                var normals: [Float]
                let raw = try (attributes["NORMAL"] as? Int).map { try floats($0, components: 3) } ?? []
                if raw.count == local.count {
                    normals = [Float](repeating: 0, count: raw.count)
                    for v in 0..<count {
                        let x = raw[v * 3], y = raw[v * 3 + 1], z = raw[v * 3 + 2]
                        for axis in 0..<3 { normals[v * 3 + axis] = world[axis] * x + world[4 + axis] * y + world[8 + axis] * z }
                    }
                } else {
                    normals = smoothNormals(positions, triangles)
                }
                normalize(&normals)
                if determinant(world) < 0 {
                    // A mirrored node turns triangles inside out; flip them back.
                    var flipped = triangles
                    var t = 0
                    while t + 2 < flipped.count { flipped.swapAt(t + 1, t + 2); t += 3 }
                    out.append(HubGLBMesh(positions: positions, normals: normals, indices: flipped, color: color(primitive), name: name))
                } else {
                    out.append(HubGLBMesh(positions: positions, normals: normals, indices: triangles, color: color(primitive), name: name))
                }
            }
            return out
        }

        private func color(_ primitive: [String: Any]) -> [Float]? {
            guard let index = primitive["material"] as? Int,
                  let materials = json["materials"] as? [[String: Any]], materials.indices.contains(index) else { return nil }
            let pbr = materials[index]["pbrMetallicRoughness"] as? [String: Any]
            guard let factor = pbr?["baseColorFactor"] as? [NSNumber], factor.count == 4 else { return [1, 1, 1, 1] }
            return factor.map { $0.floatValue }
        }

        private func view(_ accessorIndex: Int) throws -> (accessor: [String: Any], start: Int, stride: Int?, length: Int) {
            guard let accessors = json["accessors"] as? [[String: Any]], accessors.indices.contains(accessorIndex),
                  let viewIndex = accessors[accessorIndex]["bufferView"] as? Int,
                  let views = json["bufferViews"] as? [[String: Any]], views.indices.contains(viewIndex) else {
                throw HubGLBError.malformed("Missing accessor")
            }
            let accessor = accessors[accessorIndex], bufferView = views[viewIndex]
            guard (bufferView["buffer"] as? Int ?? 0) == 0 else { throw HubGLBError.malformed("External buffer") }
            let start = (bufferView["byteOffset"] as? Int ?? 0) + (accessor["byteOffset"] as? Int ?? 0)
            let length = bufferView["byteLength"] as? Int ?? 0
            let viewEnd = (bufferView["byteOffset"] as? Int ?? 0) + length
            guard start >= 0, viewEnd <= bin.count else { throw HubGLBError.malformed("Accessor past the buffer") }
            return (accessor, start, bufferView["byteStride"] as? Int, viewEnd)
        }

        private func floats(_ index: Int, components: Int) throws -> [Float] {
            let (accessor, start, stride, end) = try view(index)
            let count = accessor["count"] as? Int ?? 0
            let type = accessor["componentType"] as? Int ?? 0
            let normalized = accessor["normalized"] as? Bool ?? false
            let size: Int
            switch type {
            case 5126: size = 4
            case 5122, 5123: size = 2
            case 5120, 5121: size = 1
            default: throw HubGLBError.malformed("Component type \(type)")
            }
            let step = stride ?? size * components
            guard count >= 0, count <= HubGLB.maxVertices,
                  count == 0 || start + (count - 1) * step + size * components <= end else {
                throw HubGLBError.malformed("Accessor past its view")
            }
            var out = [Float](repeating: 0, count: count * components)
            for v in 0..<count {
                for c in 0..<components {
                    let at = start + v * step + c * size
                    let value: Float
                    switch type {
                    case 5126: value = Float(bitPattern: u32(bin, at))
                    case 5123: value = Float(u16(bin, at)) / (normalized ? 65535 : 1)
                    case 5122: value = normalized ? max(Float(Int16(bitPattern: u16(bin, at))) / 32767, -1) : Float(Int16(bitPattern: u16(bin, at)))
                    case 5121: value = Float(bin[at]) / (normalized ? 255 : 1)
                    default: value = normalized ? max(Float(Int8(bitPattern: bin[at])) / 127, -1) : Float(Int8(bitPattern: bin[at]))
                    }
                    out[v * components + c] = value.isFinite ? value : 0
                }
            }
            return out
        }

        private func integers(_ index: Int) throws -> [UInt32] {
            let (accessor, start, _, end) = try view(index)
            let count = accessor["count"] as? Int ?? 0
            let size: Int
            switch accessor["componentType"] as? Int ?? 0 {
            case 5125: size = 4
            case 5123: size = 2
            case 5121: size = 1
            default: throw HubGLBError.malformed("Index type")
            }
            guard count >= 0, count <= HubGLB.maxVertices * 3, start + count * size <= end else {
                throw HubGLBError.malformed("Indices past their view")
            }
            return (0..<count).map { i in
                let at = start + i * size
                return size == 4 ? u32(bin, at) : size == 2 ? UInt32(u16(bin, at)) : UInt32(bin[at])
            }
        }
    }

    // MARK: Math (column-major 4x4, as glTF stores it)

    static let identity: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]

    static func local(_ node: [String: Any]) -> [Float] {
        if let matrix = node["matrix"] as? [NSNumber], matrix.count == 16 { return matrix.map { $0.floatValue } }
        let t = (node["translation"] as? [NSNumber])?.map { $0.floatValue } ?? [0, 0, 0]
        let r = (node["rotation"] as? [NSNumber])?.map { $0.floatValue } ?? [0, 0, 0, 1]
        let s = (node["scale"] as? [NSNumber])?.map { $0.floatValue } ?? [1, 1, 1]
        guard t.count == 3, r.count == 4, s.count == 3 else { return identity }
        let (x, y, z, w) = (r[0], r[1], r[2], r[3])
        let rotation: [Float] = [
            1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0,
            2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0,
            2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0,
            0, 0, 0, 1
        ]
        var m = rotation
        for column in 0..<3 { for row in 0..<3 { m[column * 4 + row] *= s[column] } }
        m[12] = t[0]; m[13] = t[1]; m[14] = t[2]
        return m
    }

    static func multiply(_ a: [Float], _ b: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: 16)
        for column in 0..<4 {
            for row in 0..<4 {
                var sum: Float = 0
                for k in 0..<4 { sum += a[k * 4 + row] * b[column * 4 + k] }
                out[column * 4 + row] = sum
            }
        }
        return out
    }

    static func determinant(_ m: [Float]) -> Float {
        m[0] * (m[5] * m[10] - m[9] * m[6]) - m[4] * (m[1] * m[10] - m[9] * m[2]) + m[8] * (m[1] * m[6] - m[5] * m[2])
    }

    static func smoothNormals(_ positions: [Float], _ indices: [UInt32]) -> [Float] {
        var normals = [Float](repeating: 0, count: positions.count)
        var t = 0
        while t + 2 < indices.count {
            let a = Int(indices[t]) * 3, b = Int(indices[t + 1]) * 3, c = Int(indices[t + 2]) * 3
            let u = (positions[b] - positions[a], positions[b + 1] - positions[a + 1], positions[b + 2] - positions[a + 2])
            let v = (positions[c] - positions[a], positions[c + 1] - positions[a + 1], positions[c + 2] - positions[a + 2])
            let n = (u.1 * v.2 - u.2 * v.1, u.2 * v.0 - u.0 * v.2, u.0 * v.1 - u.1 * v.0)
            for i in [a, b, c] { normals[i] += n.0; normals[i + 1] += n.1; normals[i + 2] += n.2 }
            t += 3
        }
        return normals
    }

    static func normalize(_ normals: inout [Float]) {
        var i = 0
        while i + 2 < normals.count {
            let length = (normals[i] * normals[i] + normals[i + 1] * normals[i + 1] + normals[i + 2] * normals[i + 2]).squareRoot()
            if length > 0 { normals[i] /= length; normals[i + 1] /= length; normals[i + 2] /= length } else { normals[i + 1] = 1 }
            i += 3
        }
    }

    static func u32(_ b: [UInt8], _ at: Int) -> UInt32 {
        UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
    }

    static func u16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) | UInt16(b[at + 1]) << 8 }
}
