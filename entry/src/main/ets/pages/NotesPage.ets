import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct NotesPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.square_and_pencil'),
      title: '笔记',
      desc: '笔记与 Agent 联动记录\n后续阶段提供'
    })
  }
}
