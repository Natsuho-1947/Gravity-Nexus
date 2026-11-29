import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct OpenClawPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.gearshape_fill'),
      title: 'OpenClaw 控制',
      desc: 'OpenClaw 网关状态与控制\n待后端迁移 Mac mini 后接入'
    })
  }
}
