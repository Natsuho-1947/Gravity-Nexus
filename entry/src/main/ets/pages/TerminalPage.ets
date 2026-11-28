import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct TerminalPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.doc_plaintext'),
      title: '终端',
      desc: '远程可交互终端（命令审计）\n开发中'
    })
  }
}
