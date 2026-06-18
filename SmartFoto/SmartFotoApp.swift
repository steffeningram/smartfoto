import SwiftUI

@main
struct SmartFotoApp: App {

    var body: some Scene {
        DocumentGroup(newDocument: SmartFotoDocument()) { file in
            ProjectWindow(document: file.$document)
        }
    }
}
