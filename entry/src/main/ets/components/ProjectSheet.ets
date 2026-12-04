import { Control, Radius, SheetHeader, Space, SymbolIcon, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { Formats } from '../common/Formats';
import { ArchiveQuality, AspectRatio, MomentProject } from '../common/Types';
import { AppStore } from '../services/AppStore';
import { NewProjectForm } from './NewProjectForm';
import { ThumbImage } from './ThumbImage';

/**
 * 项目本管理（半屏面板）：切换、新建、导出备份、删除。
 * 删除是危险操作，用行内二次确认（面板里再叠一层弹窗在半屏面板上体验很差）。
 */
@ComponentV2
export struct ProjectSheet {
  @Local store: AppStore = AppStore.getInstance();
  @Local creating: boolean = false;
  @Local submitting: boolean = false;
  @Local newName: string = '';
  @Local newAspect: AspectRatio = '9:16';
  @Local newDuration: number = 1000;
  @Local newQuality: ArchiveQuality = '1080p';
  @Local formError: string = '';
  @Local pendingDelete: string = '';
  @Param embedded: boolean = false;
  @Event onDismiss: () => void = () => {};
  @Event onNeedPro: () => void = () => {};

  private async create(): Promise<void> {
    if (this.submitting) {
      return;
    }
    this.submitting = true;
    try {
      await this.store.createProject(this.newName, this.newAspect, this.newDuration, this.newQuality);
      this.formError = '';
      this.creating = false;
      this.onDismiss();
    } catch (e) {
      this.formError = (e as Error).message;
    }
    this.submitting = false;
  }

  private subtitleFor(project: MomentProject): string {
    const base = `${Formats.aspectLabel(project.aspectRatio)} · 每段 ${Formats.durationLabel(project.clipDurationMs)}`;
    return project.id === this.store.currentProjectId ? `${base} · 已记录 ${this.store.clips.length} 天` : base;
  }

  private thumbFor(project: MomentProject): string {
    return project.id === this.store.currentProjectId ? this.store.latestThumbPath() : '';
  }

  private startCreate(): void {
    if (!this.store.canAddProject()) {
      this.onNeedPro();
      return;
    }
    this.formError = '';
    this.creating = true;
  }

  @Builder
  actionIcon(icon: Resource, tint: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolIcon({ symbol: icon, iconSize: 20, color: tint })
    }
    .width(32)
    .height(32)
    .backgroundColor($r('app.color.bg_primary'))
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  projectRow(project: MomentProject) {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Stack() {
          ThumbImage({ path: this.thumbFor(project) })
        }
        .width(44)
        .height(58)
        Column({ space: 4 }) {
          Text(project.name)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitleFor(project))
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        if (project.id === this.store.currentProjectId) {
          Text('使用中')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
        }
        this.actionIcon($r('sys.symbol.trash'), $r('app.color.danger'),
          `删除「${project.name}」`, () => {
            this.pendingDelete = project.id;
          })
      }
      .width('100%')
      .onClick(async () => {
        if (project.id !== this.store.currentProjectId) {
          await this.store.selectProject(project.id);
          this.onDismiss();
        }
      })

      if (this.pendingDelete === project.id) {
        Row({ space: 10 }) {
          Text('删除后切片无法恢复')
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .layoutWeight(1)
          Button('取消')
            .height(30)
            .fontSize(13)
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(15)
            .onClick(() => {
              this.pendingDelete = '';
            })
          Button('确认删除')
            .height(30)
            .fontSize(13)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.danger'))
            .borderRadius(15)
            .onClick(async () => {
              const id = this.pendingDelete;
              this.pendingDelete = '';
              await this.store.deleteProject(id);
            })
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .borderRadius(16)
    .backgroundColor(project.id === this.store.currentProjectId ? $r('app.color.accent_soft')
      : $r('app.color.bg_card'))
  }

  build() {
    Column({ space: 12 }) {
      if (!this.embedded) {
        SheetHeader({ title: '我的项目本' })
      }
      if (this.creating) {
        NewProjectForm({
          aspect: this.newAspect,
          durationMs: this.newDuration,
          quality: this.newQuality,
          name: this.newName,
          errorText: this.formError,
          busy: this.submitting,
          onName: (value: string) => {
            this.newName = value;
          },
          onAspect: (value: AspectRatio) => {
            this.newAspect = value;
          },
          onDuration: (value: number) => {
            if (!this.store.isPro && value > AppConstants.FREE_MAX_CLIP_MS) {
              this.onNeedPro();
              return;
            }
            this.newDuration = value;
          },
          onQuality: (value: ArchiveQuality) => {
            if (!this.store.isPro && value === '4k') {
              this.onNeedPro();
              return;
            }
            this.newQuality = value;
          },
          onSubmit: () => {
            this.create();
          }
        })
      } else {
        ForEach(this.store.projects, (project: MomentProject) => {
          this.projectRow(project)
        }, (project: MomentProject) => project.id)
        Button('新建项目本')
          .width('100%')
          .height(Control.button)
          .fontSize(Type.title)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.accent_strong'))
          .borderRadius(Radius.card)
          .onClick(() => this.startCreate())
        Blank().height(24)
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 4 })
  }
}
