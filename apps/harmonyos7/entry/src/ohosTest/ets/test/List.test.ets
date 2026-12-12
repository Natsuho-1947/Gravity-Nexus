import abilityTest from './Ability.test'
import syncModelTest from './SyncModel.test'
import migrationTest from './Migration.test'
import scheduleSyncTest from './ScheduleSync.test'
import calendarSyncTest from './CalendarSync.test'

export default function testsuite() {
  abilityTest()
  syncModelTest()
  migrationTest()
  scheduleSyncTest()
  calendarSyncTest()
}
