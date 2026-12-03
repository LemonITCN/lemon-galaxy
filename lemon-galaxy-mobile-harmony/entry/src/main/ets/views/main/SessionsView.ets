import { app } from '../../model/AppModel';
import { SessionItem } from '../../model/Sessions';
import { RemoteView } from '../remote/RemoteView';
import { TerminalView, terminalBackground } from '../terminal/TerminalView';

/** 会话全屏层：当前会话（远程桌面或终端）。收起后会话在后台保持，从胶囊或侧栏回来。 */
@ComponentV2
export struct SessionsView {
  build() {
    Stack() {
      ForEach(app.sessions.items, (it: SessionItem) => {
        if (it.id === app.sessions.active?.id) {
          if (it.remote !== null) {
            RemoteView({ session: it.remote, onMinimize: () => { app.sessions.shown = false; } })
          } else if (it.terminal !== null) {
            TerminalView({ session: it.terminal, onMinimize: () => { app.sessions.shown = false; } })
          }
        }
      }, (it: SessionItem) => it.id)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(app.sessions.active?.isRemote ? Color.Black : terminalBackground())
  }
}
