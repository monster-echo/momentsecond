import { Control, Radius, SheetHeader, Space, SymbolIcon, ToastQueue, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { Formats } from '../common/Formats';
import { ArchiveQuality, AspectRatio, MomentProject } from '../common/Types';
import { AppStore } from '../services/AppStore';
import { NewProjectForm } from './NewProjectForm';
import { ThumbImage } from './ThumbImage';

/**
 * 项目本管理：切换、新建、重命名、删除，所有项目本均展示真实已记天数与最新缩略图。
 * 重命名与删除均采用行内展开交互，触控尺寸 >= 44vp。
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
  @Local editingId: string = '';
  @Local editingName: string = '';
  @Param embedded: boolean = false;
  @Event onDismiss: () => void = () => {};
  @Event onNeedPro: () => void = () => {};

  aboutToAppear(): void {
    this.store.refreshProjectSummaries().catch(() => {
    });
  }

  private async submitCreate(): Promise<void> {
    if (this.submitting) {
      return;
    }
    this.submitting = true;
    try {
      await this.store.createProject(this.newName, this.newAspect, this.newDuration, this.newQuality);
      this.formError = '';
      this.newName = '';
      this.creating = false;
      this.onDismiss();
    } catch (e) {
      this.formError = (e as Error).message;
    }
    this.submitting = false;
  }

  private async saveRename(projectId: string): Promise<void> {
    try {
      await this.store.renameProject(projectId, this.editingName);
      this.editingId = '';
      this.editingName = '';
      ToastQueue.show('项目本已重命名');
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  private subtitleFor(project: MomentProject): string {
    const count = this.store.projectCountOf(project.id);
    return `${Formats.aspectLabel(project.aspectRatio)} · 默认 ${Formats.durationLabel(project.clipDurationMs)} · 已记录 ${count} 天`;
  }

  private thumbFor(project: MomentProject): string {
    return this.store.projectThumbOf(project.id);
  }

  private startCreate(): void {
    if (!this.store.canAddProject()) {
      this.onNeedPro();
      return;
    }
    this.formError = '';
    this.creating = true;
  }

  private rowKey(project: MomentProject): string {
    const count = this.store.projectCountOf(project.id);
    const thumb = this.store.projectThumbOf(project.id);
    const active = project.id === this.store.currentProjectId ? '1' : '0';
    const edit = this.editingId === project.id ? 'e' : '';
    const del = this.pendingDelete === project.id ? 'd' : '';
    return `${project.id}_${project.updatedAt}_${count}_${thumb}_${active}_${edit}_${del}`;
  }

  @Builder
  actionIcon(icon: Resource, tint: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolIcon({ symbol: icon, iconSize: 19, color: tint })
    }
    .width(44)
    .height(44)
    .backgroundColor($r('app.color.bg_primary'))
    .border({ width: 1, color: $r('app.color.line') })
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  projectRow(project: MomentProject) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Stack() {
          ThumbImage({ path: this.thumbFor(project) })
        }
        .width(48)
        .height(64)
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(project.name)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink_primary'))
              .maxLines(1)
              .layoutWeight(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (project.id === this.store.currentProjectId) {
              Text('使用中')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.accent_text'))
            }
          }
          .width('100%')
          Text(this.subtitleFor(project))
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        this.actionIcon($r('sys.symbol.square_and_pencil'), $r('app.color.ink_primary'),
          `重命名「${project.name}」`, () => {
            this.pendingDelete = '';
            if (this.editingId === project.id) {
              this.editingId = '';
            } else {
              this.editingId = project.id;
              this.editingName = project.name;
            }
          })

        this.actionIcon($r('sys.symbol.trash'), $r('app.color.danger_text'),
          `删除「${project.name}」`, () => {
            this.editingId = '';
            this.pendingDelete = this.pendingDelete === project.id ? '' : project.id;
          })
      }
      .width('100%')
      .onClick(async () => {
        if (project.id !== this.store.currentProjectId) {
          await this.store.selectProject(project.id);
          this.onDismiss();
        }
      })

      if (this.editingId === project.id) {
        Row({ space: 8 }) {
          TextInput({ text: this.editingName, placeholder: '输入新名称' })
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.ink_primary'))
            .placeholderColor($r('app.color.ink_secondary'))
            .caretColor($r('app.color.accent'))
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.field_border') })
            .maxLength(20)
            .onChange((val: string) => {
              this.editingName = val;
            })
          Button('取消')
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.bg_card'))
            .border({ width: 1, color: $r('app.color.line') })
            .borderRadius(14)
            .onClick(() => {
              this.editingId = '';
            })
          Button('保存')
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent_solid'))
            .borderRadius(14)
            .onClick(() => {
              this.saveRename(project.id);
            })
        }
        .width('100%')
      }

      if (this.pendingDelete === project.id) {
        Row({ space: 10 }) {
          Text('删除后切片无法恢复')
            .fontSize(13)
            .fontColor($r('app.color.danger_text'))
            .layoutWeight(1)
          Button('取消')
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.bg_card'))
            .border({ width: 1, color: $r('app.color.line') })
            .borderRadius(14)
            .onClick(() => {
              this.pendingDelete = '';
            })
          Button('确认删除')
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.danger_solid'))
            .borderRadius(14)
            .onClick(async () => {
              const id = this.pendingDelete;
              this.pendingDelete = '';
              await this.store.deleteProject(id);
            })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(12)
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
        Row() {
          Button('返回列表')
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.accent_text'))
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(14)
            .onClick(() => {
              this.creating = false;
            })
        }
        .width('100%')
        .padding({ left: Space.l, right: Space.l })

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
            this.submitCreate();
          }
        })
      } else {
        ForEach(this.store.projects, (project: MomentProject) => {
          this.projectRow(project)
        }, (project: MomentProject) => this.rowKey(project))
        Button('新建项目本')
          .width('100%')
          .height(Control.button)
          .fontSize(Type.title)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.accent_solid'))
          .borderRadius(Radius.card)
          .onClick(() => this.startCreate())
        Blank().height(24)
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 4 })
  }
}
