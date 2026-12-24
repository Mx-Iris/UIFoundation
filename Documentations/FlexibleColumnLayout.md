# FlexibleColumnLayout —— 把表格富余的宽度交给指定的一列

`UIFoundationAppKit` 里管一张 `NSTableView` 或 `NSOutlineView` 列宽的对象：指定的那一列占满其余列剩下的宽度，滚动视图变宽变窄、
占位的滚动条出现或消失时都跟着，其余列不动。`sizeLastColumnToFit()` 只能给最后一列，也只在调用的那一刻算一次。

决策记录见 [`draft-floating-platter-and-flexible-column`](Evolutions/draft-floating-platter-and-flexible-column.md)。

## 用法

```swift
private lazy var columnLayout = FlexibleColumnLayout(tableView: tableView)

columnLayout.setFlexibleColumn(nameColumn)                      // 换成别的列时，它回到现在的宽度
columnLayout.setFlexibleColumn(pathColumn, defaultWidth: 200)   // 或者写明回到多宽；现在的宽度不是 200，就当作用户拖过
columnLayout.setFlexibleColumn(nil)                             // 不再有富余列
```

增删列、隐藏或显示列之后，以及把表格放进或换了滚动视图之后，调一次 `update()`：表格不会为这些发通知。

## 要注意

- **自己持有这个对象**，它不持有表格，表格也不持有它。
- **用户拖过富余列之后**，宽度从用户给的值起增减，也不再为新出现的列让出宽度。
- **连 `minWidth` 都放不下时**，其余列不变，表格横向滚动。
- **不要再打开 AppKit 的自动调宽**：表格的 `columnAutoresizingStyle`、列的 `.autoresizingMask`、大纲视图的
  `autoresizesOutlineColumn`。建对象与每次 `update()` 时它们都会被关掉；中途再打开，AppKit 改的宽度会被当成用户拖的。

## 实现要点（不要去掉）

- **与上次算出的宽度不同，就是用户拖的。** 所以上面三处自动调宽必须关着。inset 样式的表格即使不自动调宽，也会把带
  `.autoresizingMask` 的列收窄一次（macOS 27.2）。
- **可用宽度没变就不重算。** 用户把某一列拖宽时会冒出横向滚动条，它只占高度；这时重算会让指针下面的列移位。
- **边距取两侧里较小的非负值**，不看书写方向：刚切换方向时列还在原处，要等表格重排；列刚变宽时还会伸出表格的 `frame`。
- **调整途中滚动条出现或消失会再算**，最多三次，免得滚动条来回出没时停不下来。
