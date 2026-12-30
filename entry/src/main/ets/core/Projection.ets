import { systemDateTime } from '@kit.BasicServicesKit'
import { mindSporeLite as ms } from '@kit.MindSporeLiteKit'
import native from 'libscribe.so'

function now(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, true) / 1000000
}

// Deterministic binary fractions. The reference sum is exact for all 128 products.
function difference(input: Float32Array, output: Float32Array): number {
  let peak = 0
  for (let r = 0; r < 64; r++) {
    for (let c = 0; c < 64; c++) {
      let sum = 0
      for (let k = 0; k < 128; k++) {
        const w = (((k * 64 + c) * 37 + k) % 31 - 15) / 64
        sum += input[r * 128 + k] * w
      }
      peak = Math.max(peak, Math.abs(sum - output[r * 64 + c]))
    }
  }
  return peak
}

// HIAI_F is an offline-model backend, not the online Kirin graph compiler.
export function onlineNpu(): ms.NNRTDeviceDescription {
  const devices = ms.getAllNNRTDeviceDescriptions().filter((d: ms.NNRTDeviceDescription) =>
    d.deviceType() === ms.NNRTDeviceType.NNRTDEVICE_ACCELERATOR && d.deviceName() !== 'HIAI_F')
  const npu = devices.find((d: ms.NNRTDeviceDescription) => d.deviceName().startsWith('NPU_'))
  if (!devices.length) throw new Error('未找到可在线构图的 NNRt 加速设备')
  return npu ?? devices[0]
}

async function trial(source: ArrayBuffer, target: string): Promise<string> {
  const context: ms.Context = { target: [target] }
  let name = target
  if (target === 'nnrt') {
    const device = onlineNpu()
    context.nnrt = { deviceID: device.deviceID() }
    name += ':' + device.deviceName() + ':' + device.deviceID().toString()
  } else {
    context.cpu = { threadNum: 4, precisionMode: 'enforce_fp32' }
  }
  const start = now()
  const model = await ms.loadModelFromBuffer(source, context)
  const build = now() - start
  const inputs = model.getInputs()
  if (!inputs || inputs.length !== 1 || inputs[0].shape.join(',') !== '64,128' || inputs[0].dataSize !== 32768 ||
    inputs[0].dtype !== ms.DataType.NUMBER_TYPE_FLOAT32) throw new Error('矩阵输入布局不符')
  const data = new Float32Array(8192)
  let peak = 0
  let total = 0
  for (let pass = 0; pass <= 5; pass++) {
    for (let i = 0; i < data.length; i++) data[i] = ((i * 17 + pass * 5) % 29 - 14) / 64
    inputs[0].setData(data.buffer as ArrayBuffer)
    const begin = now()
    const outputs = await model.predict(inputs)
    if (pass > 0) total += now() - begin
    if (outputs.length !== 1 || outputs[0].shape.join(',') !== '64,64' || outputs[0].dataSize !== 16384 ||
      outputs[0].dtype !== ms.DataType.NUMBER_TYPE_FLOAT32) throw new Error('矩阵输出布局不符')
    peak = Math.max(peak, difference(data, new Float32Array(outputs[0].getData())))
    if (!Number.isFinite(peak)) throw new Error('矩阵输出有非有限值')
  }
  return `${name} ${peak <= 0.01 ? '数值通过' : '数值不符'}，最大误差 ${peak}，构建 ${build.toFixed(3)} ms，预热后 5 次均值 ${(total / 5).toFixed(3)} ms`
}

export async function projection(source: Uint8Array): Promise<string> {
  if (!native.probe().includes('HIAI_F')) return native.testAccel()
  const lines: string[] = ['MindSpore Lite MatMul FP32 64×128×64（请求后端，不证明实际算子位置）']
  for (const target of ['cpu', 'nnrt']) {
    try { lines.push(await trial(source.slice().buffer as ArrayBuffer, target)) }
    catch (e) { lines.push(target + ' 未通过：' + ((e as Error).message || '无法完成测试')) }
  }
  return lines.join('\n')
}
