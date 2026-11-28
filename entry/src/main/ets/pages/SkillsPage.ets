import { FeaturePlaceholder } from '../components/FeaturePlaceholder';

@Component
export struct SkillsPage {
  build() {
    FeaturePlaceholder({
      icon: $r('sys.symbol.wand_and_stars'),
      title: '技能',
      desc: '技能管理与配置\n后续阶段提供'
    })
  }
}
