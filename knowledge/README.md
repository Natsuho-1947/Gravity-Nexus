# GNX Knowledge Base / GNX 知识库

This directory preserves durable project context that is useful across conversations and coding sessions.  
此目录用于保存能够跨聊天会话和开发会话复用的长期项目上下文。

## How the repository is divided / 仓库内容划分

- `docs/`: current structured product and engineering specification.  
  `docs/`：当前正式的产品与工程规范。
- `docs/DECISIONS.md`: user-confirmed decisions and their rationale.  
  `docs/DECISIONS.md`：用户已确认的决策及其理由。
- `knowledge/DISCUSSIONS.md`: topic index and concise summaries of important discussions.  
  `knowledge/DISCUSSIONS.md`：主题索引和重要讨论的精炼摘要。
- `knowledge/DESIGN_NOTES.md`: interaction, industrial-design, and visual-language notes.  
  `knowledge/DESIGN_NOTES.md`：交互、工业设计和视觉语言笔记。
- `knowledge/TECHNICAL_RESEARCH.md`: technical findings, constraints, and verification status.  
  `knowledge/TECHNICAL_RESEARCH.md`：技术发现、约束和验证状态。
- `knowledge/OPEN_QUESTIONS.md`: unresolved choices and items requiring tests or research.  
  `knowledge/OPEN_QUESTIONS.md`：尚未解决的选择，以及需要测试或研究的问题。
- `knowledge/CHAT_HISTORY.md`: curated pointers and summaries, not a full raw transcript archive.  
  `knowledge/CHAT_HISTORY.md`：经过筛选的讨论索引与摘要，而不是完整原始聊天记录库。

## Status labels / 状态标签

- **Confirmed** — explicitly agreed by the user or verified in the project.  
  **Confirmed（已确认）**——用户明确同意或已在项目中验证。
- **Working assumption** — a useful provisional direction that may change.  
  **Working assumption（工作假设）**——当前有用但未来可能调整的临时方向。
- **To verify** — depends on documentation, device testing, or implementation evidence.  
  **To verify（待验证）**——需要通过文档、设备测试或实现结果确认。
- **Open** — no decision has been made.  
  **Open（待决定）**——目前尚未作出决定。

## Bilingual format / 双语格式

Write English first and place the matching Chinese translation immediately after each paragraph or bullet. Keep the two versions aligned in meaning. Do not split the same content into distant language sections.  
英文在前，并在每个段落或列表项后立即放置对应的中文翻译。两种语言的含义必须一致，不要将同一内容拆分到相距很远的语言章节中。

Keep code, identifiers, API names, commands, and standard technical terms unchanged when translation would reduce precision; explain them in Chinese nearby when useful.  
如果翻译会降低准确性，则代码、标识符、API 名称、命令和标准技术术语保留原文；必要时在附近补充中文解释。

## Update policy / 更新规则

1. Capture durable outcomes, not every conversational turn.  
   记录长期有效的讨论成果，而不是每一句聊天。
2. Keep original chat transcripts outside the repository unless the user explicitly asks to archive them.  
   除非用户明确要求归档，否则完整原始聊天记录不进入仓库。
3. Do not automatically import every ChatGPT conversation. A new conversation should only add relevant project context after review.  
   不要自动导入每一段 ChatGPT 对话；新会话的内容只有经过筛选后，才能作为相关项目上下文加入。
4. Never store passwords, API keys, tokens, private account identifiers, or unrelated personal information.  
   绝不保存密码、API Key、Token、私人账户标识或无关个人信息。
5. Include dates when they help establish freshness; use the actual discussion date when known and do not invent one.  
   日期有助于判断信息时效性时应予以记录；使用已知的真实讨论日期，不得编造日期。
6. When a confirmed requirement changes, update the canonical document and add a decision-log entry where appropriate.  
   已确认需求发生变化时，应更新对应的权威文档，并在适当情况下补充决策记录。
7. Prefer concise summaries with links to canonical docs over duplicated copies.  
   优先使用精炼摘要并链接到权威文档，避免重复保存相同内容。

The repository is the durable project reference, but it is not a live mirror of ChatGPT. Updates must be deliberately prepared and committed.  
仓库是项目的长期参考资料，但不是 ChatGPT 的实时镜像；每次更新都需要经过整理并主动提交。
