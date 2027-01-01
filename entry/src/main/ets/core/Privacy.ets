import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'

export const startPage: string = 'pages/Index'
export const privacyLabel: string = '隐私政策'
export const usageLabel: string = '用户协议及服务政策'

export async function viewDocument(ctx: common.UIAbilityContext, policy: boolean): Promise<string> {
  const data = await ctx.resourceManager.getRawFileContent(policy ? 'privacy.txt' : 'agreement.txt')
  const text = util.TextDecoder.create('utf-8').decodeToString(data)
  if (!text.trim()) throw new Error('文档内容为空')
  return text
}
