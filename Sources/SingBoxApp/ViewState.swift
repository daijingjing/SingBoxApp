import SwiftUI

/// 兼容实现：当使用 Command Line Tools（没有 Xcode 的 SwiftUI 宏插件）构建时，
/// SDK 里的 `@State` 是一个宏，无法编译。这里用 `@StateObject` 包装出等价行为。
final class ViewStateBox<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

@propertyWrapper
struct VState<Value>: DynamicProperty {
    @StateObject private var box: ViewStateBox<Value>

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: ViewStateBox(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> { $box.value }
}
