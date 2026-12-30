import { fileIo as fs, hash } from '@kit.CoreFileKit'
import { mindSporeLite as ms } from '@kit.MindSporeLiteKit'
import { onlineNpu } from './Projection'

const expected = '3f5a1b8f8aa52d6c1b36661210f541cbc6bd995fc73e5e7e15b59f39a86114fb'

export class EncoderRun {
  target: string = ''
  device: string = ''
  buildMs: number = 0
  predictMs: number[] = []
  outputs: string[] = []
  error: string = ''
}

// Only called by the private, opt-in validation suite, never by the normal queue.
async function run(dir: string, modelPath: string, mel: ArrayBuffer, result: EncoderRun): Promise<void> {
  const context: ms.Context = { target: [result.target] }
  if (result.target === 'cpu') {
    context.cpu = { threadNum: 4, precisionMode: 'enforce_fp32' }
  } else {
    const accelerator = onlineNpu()
    result.device = accelerator.deviceName() + ":" + accelerator.deviceID().toString()
    context.nnrt = { deviceID: accelerator.deviceID() }
  }
  const start = Date.now()
  const model = await ms.loadModelFromFile(modelPath, context)
  result.buildMs = Date.now() - start
  const inputs = model.getInputs()
  if (!inputs || inputs.length !== 1 || inputs[0].shape.join(',') !== '1,80,3000' || inputs[0].dataSize !== mel.byteLength ||
    inputs[0].dtype !== ms.DataType.NUMBER_TYPE_FLOAT32) throw new Error('编码器输入布局与预期不一致')
  let outputs: ms.MSTensor[] = []
  for (let i = 0; i < 4; i++) {
    inputs[0].setData(mel)
    const begin = Date.now()
    outputs = await model.predict(inputs)
    result.predictMs.push(Date.now() - begin)
  }
  if (outputs.length !== 2) throw new Error('编码器输出数目不正确')
  for (let i = 0; i < outputs.length; i++) {
    const x = outputs[i]
    if (x.shape.join(',') !== '6,1,1500,512' || x.dtype !== ms.DataType.NUMBER_TYPE_FLOAT32 ||
      x.dataSize !== 18432000) throw new Error('编码器输出布局与预期不一致')
    const data = x.getData()
    const file = await fs.open(`${dir}/out/${result.target}${i}.bin`, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try { if (await fs.write(file.fd, data) !== x.dataSize) throw new Error('张量写入不完整') }
    finally { fs.closeSync(file) }
    result.outputs.push(x.name)
  }
}

export async function checkEncoder(dir: string, progress: (s: string) => void,
  save: (item: EncoderRun) => void): Promise<void> {
  const path = dir + '/base-stable.ms'
  if ((await hash.hash(path, 'sha256')).toLowerCase() !== expected) throw new Error('编码器校验未通过')
  const mel = new ArrayBuffer(960000)
  const file = await fs.open(dir + '/mel.bin', fs.OpenMode.READ_ONLY)
  try { if (await fs.read(file.fd, mel) !== mel.byteLength) throw new Error('语音特征文件不完整') }
  finally { fs.closeSync(file) }
  for (const target of ['cpu', 'nnrt']) {
    const result = new EncoderRun()
    result.target = target
    progress('Whisper Base 浮点编码器 · 请求 ' + target)
    try { await run(dir, path, mel, result) }
    catch (e) { result.error = (e as Error).message || '推理未完成' }
    save(result)
  }
}
