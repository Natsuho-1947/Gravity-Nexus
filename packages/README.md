# Shared Packages
# 共享模块

Packages contain technology-neutral contracts, schemas, protocol definitions, test vectors, and reusable logic that has more than one real consumer. Keep platform-native application code inside `apps/`.

共享模块用于存放与技术栈无关的契约、Schema、协议定义、测试向量，以及确实被多个平台使用的可复用逻辑。平台原生应用代码保留在 `apps/`。

Do not add a package manager or publishable package setup until the implementation requires it. Each package directory documents its intended boundary before code is added.

在实际实现有需要之前，不要引入包管理器或发布型软件包配置。每个模块先明确职责边界，再逐步添加代码。
