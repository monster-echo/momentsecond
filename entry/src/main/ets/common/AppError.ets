/** 面向用户的一句话错误：UI 直接展示 message。 */
export class AppError extends Error {
  /** 需要升级 Pro 才能继续时为 true，UI 据此弹付费预览而不是普通报错。 */
  needsPro: boolean;

  constructor(message: string, needsPro: boolean = false) {
    super(message);
    this.name = 'AppError';
    this.needsPro = needsPro;
  }
}
