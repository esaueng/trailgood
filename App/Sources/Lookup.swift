/// Reads something for a screen, and hands it over only while it is still wanted. What is read for an older edition can be
/// there after that for the newer one, and must not take its place.
@MainActor
func lookUp<Value>(_ read: () async -> Value, then use: (Value) -> Void) async {
    let value = await read()
    if !Task.isCancelled { use(value) }
}
