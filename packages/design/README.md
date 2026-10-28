# 设计 token

HOCON 仍是唯一设计源，生成器把颜色、字体、字号、间距、圆角与阴影转换为三端常量。

```text
packages/design/
├── generator/   # HOCON → Swift / Kotlin / Dart 生成器（纯 Dart CLI）
└── generated/   # 入库的生成物
```

生成源当前位于 `apps/desktop/assets/themes/`。生成器抽取与三端接入属于 P0 后续任务。
