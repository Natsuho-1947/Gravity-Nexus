import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct ModelsPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.bolt_fill'),
      title: '大模型',
      desc: '接入的大模型切换与 Provider 管理\n一键接入即将开放'
    })
  }
}
