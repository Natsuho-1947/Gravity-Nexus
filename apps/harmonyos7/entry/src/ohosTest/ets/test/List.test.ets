import abilityTest from './Ability.test'
import syncModelTest from './SyncModel.test'
import migrationTest from './Migration.test'

export default function testsuite() {
  abilityTest()
  syncModelTest()
  migrationTest()
}
