import Foundation

do {
    try DragController().run()
} catch {
    fputs("mwm: \(error)\n", stderr)
    exit(1)
}
