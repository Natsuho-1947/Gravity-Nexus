import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct GroupsPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.person_3'),
      title: '群组',
      desc: '群组功能规划中\nGNX 联邦通讯就绪后开放'
    })
  }
}
