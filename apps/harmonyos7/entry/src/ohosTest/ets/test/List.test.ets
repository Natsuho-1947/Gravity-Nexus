import abilityTest from './Ability.test'
import syncModelTest from './SyncModel.test'
import migrationTest from './Migration.test'
import scheduleSyncTest from './ScheduleSync.test'
import calendarSyncTest from './CalendarSync.test'
import mapLauncherTest from './MapLauncher.test'
import storageClientTest from './StorageClient.test'
import folderSyncTest from './FolderSync.test'
import themeStoreTest from './ThemeStore.test'
import clipboardSyncTest from './ClipboardSync.test'
import notesSyncTest from './NotesSync.test'
import notesRichTextTest from './NotesRichText.test'
import windowCloseTest from './WindowClose.test'

export default function testsuite() {
  abilityTest()
  syncModelTest()
  migrationTest()
  scheduleSyncTest()
  calendarSyncTest()
  mapLauncherTest()
  storageClientTest()
  folderSyncTest()
  themeStoreTest()
  clipboardSyncTest()
  notesSyncTest()
  notesRichTextTest()
  windowCloseTest()
}
