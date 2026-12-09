import { app } from '../../model/AppModel';
import { Route, TargetRef } from '../../model/Navigator';
import { baseName, readText, writeText, fileSaved } from '../../model/Files';
import { theme, Type } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { InlineBar, BarTextButton } from '../../components/Bars';
import { EmptyState, ActivityIndicator } from '../../components/Controls';
import { IosAlert, AlertAction, AlertRole, iosAlertOptions } from '../../components/Dialogs';

/*
 * FileEditor(target, path)：文本文件查看与编辑（照安卓 FileEditorScreen + FileEditorRoute）。
 * 整页代码底色，导航栏标题是文件名、下面一行路径；右上「保存」（有改动才可点、保存中转圈）；
 * 有未保存的修改时点返回要确认（继续编辑 / 放弃）。
 */
@ComponentV2
export struct FileEditorRoute {
  @Param @Require route: Route;
  @Param showBack: boolean = true;
  @Local original: string | null = null;
  @Local text: string | null = null;
  @Local error: string = '';
  @Local saving: boolean = false;
  @Local confirmDiscard: boolean = false;
  private unregisterBack: () => void = () => {};

  aboutToAppear(): void {
    // 系统返回与左上返回都先问这里：有未保存的修改就弹「继续编辑 / 放弃」（安卓 BackHandler(enabled = dirty)）
    this.unregisterBack = app.nav.onBack(this.route, () => {
      if (!this.dirty()) {
        return false;
      }
      this.confirmDiscard = true;
      return true;
    });
    readText(this.target(), this.route.path).then((s: string) => {
      this.original = s;
      this.text = s;
    }).catch((e: Object) => {
      this.error = errorText(e);
    });
  }

  aboutToDisappear(): void {
    this.unregisterBack();
  }

  private target(): TargetRef {
    return this.route.target ?? TargetRef.device('');
  }

  private dirty(): boolean {
    return this.text !== null && this.text !== this.original;
  }

  private save(): void {
    const s = this.text;
    if (s === null) {
      return;
    }
    this.saving = true;
    writeText(this.target(), this.route.path, s).then(() => {
      this.original = s;
      fileSaved.notify(this.target(), this.route.path);
      app.showToast(t('editor_saved'));
    }).catch((e: Object) => {
      app.showToast(errorText(e), true);
    }).finally(() => {
      this.saving = false;
    });
  }

  @Builder
  actions() {
    BarTextButton({
      text: t('save'),
      active: this.dirty() && this.text !== null,
      prominent: true,
      loading: this.saving,
      onTap: () => this.save()
    })
  }

  @Builder
  discardAlert() {
    IosAlert({
      alertTitle: t('editor_discard_title'),
      message: t('editor_unsaved_message'),
      actions: [
        new AlertAction(t('editor_keep_editing'), AlertRole.CANCEL, () => { this.confirmDiscard = false; }),
        new AlertAction(t('editor_discard'), AlertRole.DESTRUCTIVE, () => {
          this.confirmDiscard = false;
          app.nav.pop();
        })
      ],
      onDismiss: () => { this.confirmDiscard = false; }
    })
  }

  build() {
    Column() {
      InlineBar({
        title: baseName(this.route.path),
        subtitle: this.route.path,
        showBack: true,
        onBack: () => { app.nav.back(); },
        actions: () => { this.actions(); }
      })
      Stack() {
        if (this.error.length > 0) {
          EmptyState({ icon: Lucide.fileText, title: this.error })
        } else if (this.text === null) {
          ActivityIndicator({ indicatorSize: 26 })
        } else {
          TextArea({ text: this.text })
            .width('100%')
            .height('100%')
            .fontSize(Type.subheadline)
            .fontFamily('monospace')
            .fontColor(theme.c.label)
            .caretColor(theme.c.accent)
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .padding({ left: 16, right: 16, top: 8, bottom: 16 })
            .enableAutoFill(false)
            .onChange((v: string) => { this.text = v; })
        }
      }
      .layoutWeight(1)
      .width('100%')
      .alignContent(Alignment.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.codeBackground)
    .bindContentCover(this.confirmDiscard, this.discardAlert(), iosAlertOptions(() => { this.confirmDiscard = false; }))
  }
}
