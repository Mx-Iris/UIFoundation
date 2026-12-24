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
- **用 `frame` 摆的板，内容变大后要自己再设一次大小**（设成 `fittingSize`）：板只在拿到内容时量一次。用约束摆的会自己跟着变。
- **板摆放的约束对着容器**，不要对着板的 `superview`：macOS 26 起中间隔着一层玻璃容器，它按低于 required 的优先级排布自己的
  内容。
- **看不到玻璃，先看程序是用哪个 SDK 链接的**：低于 macOS 26 SDK 链接的程序拿不到。`swift test`、`swift run` 出来的程序记的是
  部署目标，所以也没有。
- **画布上挂着手势识别器时，板不要加进画布里**，放在旁边：AppKit 会问命中视图的每一层父视图，板拦不住它们。用容器时，画布与
  容器是兄弟，不受影响；挂在两者共同父视图上的识别器仍会收到。
- **两块板默认互不相融**，挨得再近也是两块；要融成一块，设 `meltingDistance`。

## 实现要点（不要去掉）

- **`FloatingPlatterContainerView.hitTest(_:)` 在板以外返回 `nil`。** 事件发给命中的视图，再沿父视图往上走；画布与容器是兄弟，
  容器一旦留下事件，画布永远收不到。
- **`FloatingPlatterView` 把鼠标三个键的按下、拖动、松开都覆写成空的。** 点在两个控件之间的空白处时，`NSView` 的默认实现会把
  每个事件交给下一个响应者，也就是板所在的视图；只截按下的话，画布会跟着一次它没见过开头的拖动平移。右键按下与 Control 点按只在板有自己的
  `menu` 时才照常处理。滚动照旧往上传。
- **容器的层级在 `setup()` 里搭**，不在初始化方法里：子类照本库的约定在自己的 `setup()` 里加板、激活对容器的约束时，板必须已经
  在容器里，否则没有共同的祖先，直接抛异常。
- **装板的那层视图跟着容器翻转**：子类把 `isFlipped` 覆写成 `true` 时，板的 `frame` 才与容器同一个坐标系。
- **内容放在玻璃 `contentView` 里的一个固定容器中**：只有 `contentView` 里的东西保证画在玻璃里，加成玻璃的子视图不行。内容
  本身不做 `contentView`：玻璃换 `contentView` 时，会把旧的那个从它当时所在的父视图里摘掉，内容已经搬到另一块板上也照摘。
- **胶囊的圆角在 `layout()` 里按高度算**：`NSGlassEffectView` 没有胶囊形状。
