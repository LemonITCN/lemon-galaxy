import { app } from '../../model/AppModel';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { Icon } from '../../components/Icon';
import { InfoButton, IosButton, ButtonStyle } from '../../components/Controls';
import { wakeSentMessage } from './HostCommon';

/**
 * 远程开机按钮 + 说明 i，结果就地显示在按钮下面、进行中转圈（iOS DeviceDetailSheet.wakeRow / Editors WakeSection）：
 * 详情面板、设备编辑页里用（提示条可能被面板盖住）。
 */
@ComponentV2
export struct WakeRow {
  @Param @Require deviceId: string;
  @Local waking: boolean = false;
  @Local message: string = '';
  @Local ok: boolean = false;

  private async wake(): Promise<void> {
    if (this.waking) {
      return;
    }
    this.waking = true;
    this.message = '';
    try {
      this.message = wakeSentMessage(await app.hosts.wake(this.deviceId));
      this.ok = true;
    } catch (e) {
      const msg = errorText(e);
      this.ok = false;
      this.message = msg.length > 0 ? t('wake_failed', msg) : '';
    }
    this.waking = false;
  }

  build() {
    Column() {
      Row() {
        Column() {
          IosButton({
            text: t('action_wake'),
            icon: Lucide.power,
            buttonStyle: ButtonStyle.TINTED,
            fullWidth: 1,
            loading: this.waking,
            active: !this.waking,
            onTap: () => { this.wake(); }
          })
        }
        .layoutWeight(1)
        InfoButton({ text: t('wake_info') }).margin({ left: 4 })
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
      if (this.message.length > 0) {
        Row() {
          Icon({ d: this.ok ? Lucide.circleCheck : Lucide.triangleAlert, iconSize: 15, color: this.ok ? theme.c.green : theme.c.red })
          Text(this.message)
            .fontSize(Type.footnote)
            .fontColor(this.ok ? theme.c.green : theme.c.red)
            .margin({ left: 6 })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: 20, right: 20, top: 8 })
      }
    }
    .width('100%')
  }
}
