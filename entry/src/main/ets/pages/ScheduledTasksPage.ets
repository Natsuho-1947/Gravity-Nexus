import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct ScheduledTasksPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.timer'),
      title: '任务',
      desc: '任务安排与提醒\n后续阶段提供'
    })
  }
}
