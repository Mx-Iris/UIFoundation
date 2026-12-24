# FloatingPlatterView —— 浮在画布上的控件板

`UIFoundationAppKit` 里的两个视图：`FloatingPlatterView` 是一块浮在内容上的板，macOS 26 起是系统玻璃，更早的系统是半透明
材质；`FloatingPlatterContainerView` 装几块板，盖在画布上面，板以外的点击、拖动与滚动都归画布。

决策记录见 [`draft-floating-platter-and-flexible-column`](Evolutions/draft-floating-platter-and-flexible-column.md)。

## 用法

一块板，用约束或 `frame` 摆放，大小由内容决定：

```swift
let statusPlatter = FloatingPlatterView(contentView: statusStackView)      // 圆角 8
let zoomPlatter = FloatingPlatterView(cornerStyle: .capsule, contentView: zoomStackView)
zoomPlatter.isInteractive = true                                           // 装控件时，macOS 27 起玻璃会跟随指针
```

一块画布上有几块板，或板之间的空白也要让画布收到点击时，用容器：

```swift
let controls = FloatingPlatterContainerView()
view.addSubview(canvasView)
view.addSubview(controls)              // 与画布并列，盖在它上面
controls.addPlatterView(zoomPlatter)
zoomPlatter.translatesAutoresizingMaskIntoConstraints = false
NSLayoutConstraint.activate([
    zoomPlatter.centerXAnchor.constraint(equalTo: controls.centerXAnchor),
    zoomPlatter.bottomAnchor.constraint(equalTo: controls.bottomAnchor, constant: -12),
])
```

板的位置有自己的一套规则（例如放不下就上下叠）时，继承容器，在 `layout()` 里按每块板的 `fittingSize` 设 `frame`：

```swift
final class MapControlsView: FloatingPlatterContainerView {
    override func layout() {
        super.layout()
        zoomPlatter.frame = NSRect(origin: NSPoint(x: 12, y: 12), size: zoomPlatter.fittingSize)
    }
}
```

## 要注意

- **内容贴着板的边**，板不留边距；边距留在内容里（例如 `NSStackView.edgeInsets`）。
- **板摆放的约束对着容器**，不要对着板的 `superview`：macOS 26 起中间隔着一层玻璃容器，它按低于 required 的优先级排布自己的
  内容。
- **看不到玻璃，先看程序是用哪个 SDK 链接的**：低于 macOS 26 SDK 链接的程序拿不到。`swift test`、`swift run` 出来的程序记的是
  部署目标，所以也没有。
- **两块板默认互不相融**，挨得再近也是两块；要融成一块，设 `meltingDistance`。

## 实现要点（不要去掉）

- **`FloatingPlatterContainerView.hitTest(_:)` 在板以外返回 `nil`。** 事件发给命中的视图，再沿父视图往上走；画布与容器是兄弟，
  容器一旦留下事件，画布永远收不到。
- **`FloatingPlatterView.mouseDown(with:)` 是空的。** 点在两个控件之间的空白处时，`NSView` 的默认实现会把事件交给下一个响应者，
  也就是板所在的视图。
- **内容放进玻璃的 `contentView`**，不是加成玻璃的子视图：只有前者保证画在玻璃里。
- **胶囊的圆角在 `layout()` 里按高度算**：`NSGlassEffectView` 没有胶囊形状。
