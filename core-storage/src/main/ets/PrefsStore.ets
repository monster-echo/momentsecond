import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

/**
 * 轻量键值偏好封装。
 *
 * 两种打开方式：首帧之前用 openSync（同步接口，避免「先浅后深」闪一下），
 * 其余场景用 open。未打开前所有读取都回落默认值，不会抛错。
 */
export class PrefsStore {
  private store: preferences.Preferences | null = null;
  private readonly name: string;

  constructor(name: string) {
    this.name = name;
  }

  openSync(context: common.Context): void {
    this.store = preferences.getPreferencesSync(context, { name: this.name });
  }

  async open(context: common.Context): Promise<void> {
    this.store = await preferences.getPreferences(context, this.name);
  }

  get isOpened(): boolean {
    return this.store !== null;
  }

  getString(key: string, defaultValue: string): string {
    if (!this.store) {
      return defaultValue;
    }
    const raw = this.store.getSync(key, defaultValue) as preferences.ValueType;
    return typeof raw === 'string' ? raw : defaultValue;
  }

  getBool(key: string, defaultValue: boolean): boolean {
    if (!this.store) {
      return defaultValue;
    }
    const raw = this.store.getSync(key, defaultValue) as preferences.ValueType;
    return typeof raw === 'boolean' ? raw : defaultValue;
  }

  getNumber(key: string, defaultValue: number): number {
    if (!this.store) {
      return defaultValue;
    }
    const raw = this.store.getSync(key, defaultValue) as preferences.ValueType;
    return typeof raw === 'number' ? raw : defaultValue;
  }

  getStringSet(key: string): string[] {
    if (!this.store) {
      return [];
    }
    const raw = this.store.getSync(key, []) as preferences.ValueType;
    return raw instanceof Set ? Array.from(raw as Set<string>) : [];
  }

  put(key: string, value: preferences.ValueType): void {
    if (!this.store) {
      return;
    }
    this.store.putSync(key, value);
  }

  putStringSet(key: string, values: string[]): void {
    this.put(key, new Set<string>(values));
  }

  remove(key: string): void {
    if (!this.store) {
      return;
    }
    this.store.deleteSync(key);
  }

  async flush(): Promise<void> {
    if (this.store) {
      await this.store.flush();
    }
  }
}
