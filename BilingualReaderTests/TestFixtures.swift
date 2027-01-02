import Foundation

enum TestFixtures {
    static var sampleDirectory: URL {
        Bundle.main.resourceURL!.appendingPathComponent("SampleBooks/the-conquest-of-happiness")
    }
}
