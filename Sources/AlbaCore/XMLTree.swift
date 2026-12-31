import Foundation

/// A small XML document in memory. `XMLDocument` exists only on the Mac, so both versions of the app read presets with this.
final class XMLTree: NSObject, XMLParserDelegate {
    final class Node {
        let name: String, prefix: String, uri: String
        var attributes: [(name: String, prefix: String, uri: String, value: String)] = []
        var children: [Node] = []
        fileprivate var parts: [(at: Int, text: String)] = []

        init(name: String, prefix: String, uri: String) {
            self.name = name
            self.prefix = prefix
            self.uri = uri
        }

        /// The words of this element and everything in it, in order.
        var text: String {
            var out = "", next = parts[...]
            for i in 0...children.count {
                while let p = next.first, p.at == i { out += p.text; next = next.dropFirst() }
                if i < children.count { out += children[i].text }
            }
            return out
        }

        func all(_ name: String) -> [Node] { children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }
    }

    private var open: [Node] = []
    private var root: Node?
    private var spaces: [String: [String]] = [:]

    static func read(_ data: Data) -> Node? {
        let tree = XMLTree(), parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = tree
        return parser.parse() ? tree.root : nil
    }

    private func split(_ full: String) -> (prefix: String, name: String) {
        let p = full.split(separator: ":", maxSplits: 1).map(String.init)
        return p.count == 2 ? (p[0], p[1]) : ("", full)
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI uri: String) { spaces[prefix, default: []].append(uri) }
    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) { _ = spaces[prefix]?.popLast() }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let node = Node(name: name, prefix: split(qualifiedName ?? name).prefix, uri: namespaceURI ?? "")
        node.attributes = attributes.map { key, value in
            let k = split(key)
            return (k.name, k.prefix, k.prefix.isEmpty ? "" : spaces[k.prefix]?.last ?? "", value)
        }
        if let parent = open.last { parent.children.append(node) } else { root = node }
        open.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { open.removeLast() }
    func parser(_ parser: XMLParser, foundCharacters string: String) { open.last.map { $0.parts.append(($0.children.count, string)) } }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { open.last.map { $0.parts.append(($0.children.count, String(decoding: block, as: UTF8.self))) } }
}
