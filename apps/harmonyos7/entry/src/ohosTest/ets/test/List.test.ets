import abilityTest from './Ability.test'
import syncModelTest from './SyncModel.test'
import migrationTest from './Migration.test'
import scheduleSyncTest from './ScheduleSync.test'

export default function testsuite() {
  abilityTest()
  syncModelTest()
  migrationTest()
  scheduleSyncTest()
}
