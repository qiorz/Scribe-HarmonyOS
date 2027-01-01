import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
const core = name => readFileSync(new URL(`../entry/src/main/ets/core/${name}.ets`, import.meta.url), 'utf8')
const load = async source => import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(source)).toString('base64'))
const layoutUrl = 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(core('Layout'))).toString('base64')
const { balance, wrap, columns, wordCount, editRow } = await import(layoutUrl)
export const transcript = await load(core('Transcript').replace("'./Layout'", JSON.stringify(layoutUrl)))
const { Task, clock, choose, commit, preferredTrack, selectTrack, documents, rowsFor } = transcript
export { balance, wrap, columns, wordCount, editRow, Task, clock, choose, commit, preferredTrack, selectTrack, documents, rowsFor }
