import { theme, Type } from '../../theme/Theme';
import { Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { IosAlert, AlertAction, AlertRole } from '../../components/Dialogs';

/** 文件夹可选颜色（与安卓、iOS 同一组；空为默认强调色）。 */
export const FOLDER_COLORS: string[] = ['#3B82F6', '#10B981', '#F59E0B', '#EF4444', '#8B5CF6', '#EC4899', '#6B7280'];

/**
 * 新建 / 重命名文件夹（安卓 FolderDialog）：名称 + 一排颜色色块。color 为 '' 表示默认强调色。
 * 放在 bindContentCover 里（iosAlertOptions）。
 */
@ComponentV2
export struct FolderDialog {
  @Param @Require alertTitle: string;
  @Param initialName: string = '';
  @Param initialColor: string = '';
  @Event onConfirm: (name: string, color: string) => void = (name: string, color: string) => {};
  @Event onDismiss: () => void = () => {};
  @Local name: string = '';
  @Local color: string = '';

  aboutToAppear(): void {
    this.name = this.initialName;
    this.color = this.initialColor;
  }

  @Builder
  swatch(hex: string) {
    Stack() {
      if (this.color === hex) {
        Icon({
          d: Glyphs.checkmark,
          weight: Glyphs.checkmarkWeight,
          iconSize: 13,
          color: hex.length > 0 ? Color.White : theme.c.label
        })
      }
    }
    .width(28)
    .height(28)
    .borderRadius(14)
    .backgroundColor(hex.length > 0 ? hex : Color.Transparent)
    .border({ width: hex.length > 0 ? 0 : 1.5, color: theme.c.secondaryLabel, radius: 14 })
    .onClick(() => { this.color = hex; })
  }

  @Builder
  body() {
    Column() {
      TextInput({ text: this.name, placeholder: t('folder_name') })
        .fontSize(Type.body)
        .fontColor(theme.c.label)
        .placeholderColor(theme.c.tertiaryLabel)
        .caretColor(theme.c.accent)
        .height(48)
        .padding({ left: 14, right: 14 })
        .borderRadius(14)
        .backgroundColor(theme.c.tertiaryFill)
        .defaultFocus(true)
        .onChange((v: string) => { this.name = v; })
      Text(t('folder_color'))
        .fontSize(Type.footnote)
        .fontColor(theme.c.secondaryLabel)
        .margin({ top: 14, bottom: 8 })
      Row() {
        this.swatch('')
        ForEach(FOLDER_COLORS, (hex: string) => {
          this.swatch(hex)
        }, (hex: string) => hex)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    IosAlert({
      alertTitle: this.alertTitle,
      actions: [
        new AlertAction(t('cancel'), AlertRole.CANCEL, () => this.onDismiss()),
        new AlertAction(t('ok'), AlertRole.PREFERRED, () => {
          this.onConfirm(this.name.trim(), this.color);
          this.onDismiss();
        }, this.name.trim().length > 0)
      ],
      hasContent: true,
      content: () => { this.body(); },
      onDismiss: () => this.onDismiss()
    })
  }
}
