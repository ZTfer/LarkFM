import Foundation
import LarkFMCore
import Testing

func repositoryRoot(filePath: String = #filePath) throws -> URL {
    var url = URL(fileURLWithPath: filePath)
    for _ in 0..<12 {
        url.deleteLastPathComponent()
        let marker = url.appendingPathComponent("packages/contracts/feeds/native-v1/vectors/feed-key.json")
        if FileManager.default.fileExists(atPath: marker.path) {
            return url
        }
    }
    throw PersistenceError.notFound
}

private struct BehaviorCase<Result: Decodable>: Decodable {
    let events: [String]
    let expected: Result
}

func behaviorExpectation<Result: Decodable>(_ id: String, events: [String]) throws -> Result {
    let file = try repositoryRoot().appendingPathComponent(
        "packages/contracts/behavior/native-v1/cases/\(id)/expected.json"
    )
    let scenario = try JSONDecoder().decode(BehaviorCase<Result>.self, from: Data(contentsOf: file))
    #expect(scenario.events == events)
    return scenario.expected
}
