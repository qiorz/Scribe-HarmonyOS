import { common } from '@kit.AbilityKit'
import { privacyManager } from '@kit.AppGalleryKit'
import { url } from '@kit.ArkTS'

export const startPage: string = 'pages/PrivacyStart'

export function hasPrivacyConsent(): boolean {
  try {
    const results = privacyManager.getAppPrivacyResult()
    return results.some((item: privacyManager.AppPrivacyResult) =>
      item.type === privacyManager.AppPrivacyType.PRIVACY_AGREEMENT) &&
      results.every((item: privacyManager.AppPrivacyResult) =>
        item.result === privacyManager.AppPrivacyResultType.FULL_MODE_AGREED)
  } catch {
    // Missing service, delayed provisioning and query errors must not enable business code.
    return false
  }
}

export const privacyLabel: string = '隐私政策（通过系统打开）'
export const usageLabel: string = '用户协议（通过系统打开）'

// This release has one agreement per type. Never guess between multiple documents.
export async function viewDocument(ctx: common.UIAbilityContext, policy: boolean): Promise<string> {
  const info = privacyManager.getAppPrivacyMgmtInfo()
  if (info.type !== privacyManager.AppPrivacyMgmtType.FULL_MODE) throw new Error('未启用协议托管')
  const kind = policy ? privacyManager.AppPrivacyLinkType.PRIVACY_STATEMENT_LINK :
    privacyManager.AppPrivacyLinkType.USER_AGREEMENT_LINK
  const matches = info.privacyInfo.filter((link: privacyManager.AppPrivacyLink) => link.type === kind)
  if (matches.length !== 1) throw new Error('未取得唯一的协议链接')
  const target = matches[0].url
  if (info.privacyInfo.some((link: privacyManager.AppPrivacyLink) => link.type !== kind && link.url === target)) {
    throw new Error('协议链接重复')
  }
  if (!/^https:\/\/[^\/?#@]+([\/?#]|$)/.test(target) || /[\s\\\x00-\x1f\x7f]/.test(target)) {
    throw new Error('协议地址无效')
  }
  const uri = new url.URL(target)
  if (!uri.hostname || uri.username || uri.password || uri.protocol !== 'https:') {
    throw new Error('协议地址无效')
  }
  await ctx.openLink(target)
  return ''
}
