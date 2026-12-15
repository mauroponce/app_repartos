// Ejecutar desde la raíz del checkout de RutaHoy con Node 22+.
// Prueba aislada de la revisión y la cola. Lee el controlador de la copia de trabajo local.
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import assert from 'node:assert/strict'
const archivo = 'app/javascript/controllers/daily_planning_controller.js'
const codigo = readFileSync(archivo,'utf8').replace(/^import .*$/gm,'').replace('export default class extends Controller','class Plan extends Controller')+'\nPlan'
function nodo() {
  const hijos=new Map()
  return {dataset:{},style:{setProperty(){}},hidden:false,childElementCount:0,value:'',textContent:'',innerHTML:'',
    classList:{toggle(){},add(){},remove(){}},setAttribute(){},focus(){},showModal(){this.open=true},close(){this.open=false},
    querySelectorAll(){return []},contains(){return false},
    querySelector(q){if(!hijos.has(q)) hijos.set(q,nodo());return hijos.get(q)}
  }
}
function entorno() {
  const dia='2026-12-14'
  const ruta={id:'7',name:'Ruta de Camila · 14/12/2026',driverId:'1',driverName:'Camila',vehicleId:'',origin:'company',departure:'08:00',returnToDepot:false,weekly:true,editable:true,published:false,revision:'v1',reviewKey:'A',orderIds:['10','20'],stopIds:['110','120'],publishUrl:'/simulado/publicar',optimizeUrl:'/simulado/calcular'}
  const estado={date:dia,today:dia,customersCount:2,drivers:[{id:'1',name:'Camila'}],vehicles:[],capacityControl:false,depot:{latitude:-34,longitude:-58},defaults:{departure:'08:00',origin:'company'},runs:[ruta],orders:ruta.orderIds.map((id,i)=>({id,runId:'7',key:id,visitId:ruta.stopIds[i],customerId:id,scheduleId:i===0?'8':null,name:i?'Pedido puntual':'Visita semanal',city:'Temperley',kind:i?'delivery':'visit',items:i?[{unit:'box',quantity:2}]:[]}))}
  const resultados=[]
  const Plan=runInNewContext(codigo, {
    Controller:class{},location:{origin:'https://simulado.invalid',pathname:'/admin/planificar-rutas',href:'https://simulado.invalid/admin/planificar-rutas'},
    crypto:{randomUUID:()=>'id-local'},document:{activeElement:null,querySelector(){return null}},history:{replaceState(){}},URL,URLSearchParams,AbortController,AbortSignal,
    fetch:async()=>({ok:true,status:200,json:async()=>structuredClone(estado),headers:{get(){return ''}}})
  })
  const p=new Plan()
  for(const t of Plan.targets) p[t+'Target']=nodo()
  p.element=nodo(); p.workspace=structuredClone(estado);p.statusUrlValue='/simulado/estado'
  p.connected=true;p.filterState={query:'',city:'',link:'',time:'',unlocated:false}
  p.loadDestination('7')
  p.renderMap=()=>{};p.saveView=()=>{}
  p.request=async(url,method,data)=>{
    resultados.push({url,method,data})
    return url===ruta.optimizeUrl?{proposal_id:31,message:'En cola'}:{follow_up_url:'/simulado/seguimiento'}
  }
  p.render()
  return {p,ruta,estado,resultados}
}
const propuesta=(status,id=31,ids=[120,110])=>({id,status,current:status==='ready',fingerprint:'huella'+id,result:{improved:true,proposed:{feasible:true,visit_ids:ids,stops:[]},original:{feasible:true,visit_ids:[110,120],stops:[]}}})
for(const inicial of ['queued','processing','ready']){
  const {p,ruta}=entorno()
  ruta.proposal=propuesta(inicial)
  await p.startReview(true)
  const primero={espera:Boolean(p.pendingOptimize),modo:p.mode,aviso:p.noticeTarget.textContent}
  ruta.proposal=propuesta('ready')
  assert.equal(await p.refreshStatus(true),true)
  assert.equal(p.mode, 'review')
  assert.equal(p.choice, 'proposed')
  if (inicial !== 'ready') { assert.equal(primero.espera, true); assert.equal(primero.modo, 'edit'); assert.match(primero.aviso, /Optimizando/) }
  console.log('Optimización',inicial,'→ ready',primero,'resultado',p.mode,p.choice)
}
{
  const {p,ruta}=entorno()
  ruta.proposal=propuesta('queued')
  await p.startReview(true)
  ruta.proposal=propuesta('processing')
  assert.equal(await p.refreshStatus(true),true)
  assert.equal(p.mode,'edit')
  assert.ok(p.pendingOptimize)
  ruta.proposal=propuesta('ready')
  await p.refreshStatus(true)
  assert.equal(p.mode,'review')
  assert.equal(p.choice,'proposed')
}
{
  const {p,ruta}=entorno()
  ruta.proposal=propuesta('ready')
  ruta.proposal.result.improved=false
  await p.startReview(true)
  assert.equal(p.mode,'review')
  assert.equal(p.choice,'current')
}
for(const status of ['failed','expired']){
  const {p,ruta}=entorno()
  ruta.proposal=propuesta('queued')
  await p.startReview(true)
  ruta.proposal=propuesta(status)
  await p.refreshStatus(true)
  assert.equal(p.pendingOptimize,null)
  assert.equal(p.mode,'edit')
}
for(const status of ['failed','expired','discarded']){
  const {p,ruta}=entorno()
  ruta.proposal=propuesta(status)
  await p.startReview(true)
  assert.equal(p.pendingOptimize,null)
  assert.doesNotMatch(p.noticeTarget.textContent,/Optimizando recorrido/)
}
{
  const {p}=entorno()
  p.request=async()=>{throw new Error('Sin conexión')}
  await p.startReview(true)
  assert.equal(p.pendingOptimize,null)
  assert.equal(p.mode,'edit')
  assert.match(p.actionErrorTarget.textContent,/reintentar la optimización/)
}
{
  const {p,ruta}=entorno()
  ruta.proposal=propuesta('queued')
  await p.startReview(true)
  ruta.proposal=propuesta('queued',32)
  await p.refreshStatus(true)
  assert.equal(p.pendingOptimize,null)
  assert.equal(p.mode,'edit')
}
{
  const {p,ruta}=entorno()
  ruta.proposal=propuesta('queued')
  await p.startReview(true)
  await p.reviewManual()
  assert.equal(p.mode,'review')
  assert.equal(p.choice,'current')
  ruta.proposal=propuesta('ready')
  await p.refreshStatus(true)
  assert.equal(p.choice,'current')
}
{
  const {p,ruta,resultados}=entorno()
  await p.startReview(false)
  await p.publish()
  assert.equal(p.publishDialogTarget.open,true)
  assert.equal(resultados.length,0)
  ruta.reviewKey='B'
  await p.publish(true)
  assert.equal(resultados.length, 0)
  console.log('Manual. Clave revisada A, después de cambiar a B',resultados)
}
{
  const {p,ruta,resultados}=entorno()
  await p.startReview(false)
  await p.publish()
  assert.equal(p.publishDialogTarget.open,true)
  ruta.revision='v2'; ruta.departure='09:00'; ruta.reviewKey='B'
  await p.refreshStatus(true)
  assert.equal(p.publishDialogTarget.open,false)
  assert.equal(resultados.filter(x=>x.url===ruta.publishUrl).length,0)
}
{
  const {p,ruta,resultados}=entorno()
  p.workspace.orders[0].revision='o1'
  await p.omitWeekly({currentTarget:{dataset:{id:'10'}}})
  const request=resultados.find(row=>row.url.endsWith('/omitir'))
  assert.equal(request.data.order_revision,'o1')
  assert.equal(request.data.run_id,ruta.id)
  assert.equal(request.data.run_revision,ruta.revision)
  assert.equal(request.data.review_key,ruta.reviewKey)
  assert.equal(resultados.some(row=>row.url===p.saveUrlValue),false)
}
for (const frequency of ['once', 'weekly']) {
  const {p,ruta,estado}=entorno()
  Object.assign(ruta,{weekly:false,orderIds:['10'],stopIds:['110']})
  Object.assign(estado.orders[1],{runId:null,visitId:null,scheduleId:'9',kind:'visit',items:[]})
  p.workspace=structuredClone(estado);p.loadDestination('7');p.conflictTarget.hidden=true;p.render()
  p.toggleOrder({target:{value:'20',checked:true}})
  p.settings={...p.settings,vehicleId:'25',departure:'09:15',origin:'open',returnToDepot:false}
  p.driverId='1'
  p.frequencyChanged({currentTarget:{value:'weekly'}})
  if (frequency === 'once') p.frequencyChanged({currentTarget:{value:'once'}})
  const requests=[]
  p.saveUrlValue='/simulado/guardar'
  p.request=async(url,method,data)=>{
    requests.push({url,method,data})
    if (!url.endsWith('/omitir')) throw new Error('La carga simulada se detuvo antes del guardado')
    estado.orders=estado.orders.filter(order=>order.id!=='10');estado.runs=[]
    return {empty:true,run_revision:'v2',message:'El borrador quedó sin paradas y se cerró.'}
  }
  await p.omitWeekly({currentTarget:{dataset:{id:'10'}}})
  assert.equal(p.runId,null)
  assert.deepEqual([...p.selectedIds],['20'])
  assert.equal(p.frequency,frequency)
  assert.equal(p.frequencyExplicit,true)
  assert.equal(p.driverId,'1')
  assert.equal(p.settings.vehicleId,'25')
  assert.equal(p.settings.departure,'09:15')
  assert.equal(p.settings.origin,'open')
  assert.equal(p.settings.returnToDepot,false)
  assert.equal(p.conflicted,false)
  assert.equal(p.conflictTarget.hidden,true)
  assert.equal(p.dirty,true)
  assert.equal(requests.length,1)
  await p.saveDraft()
  assert.equal(requests.find(row=>row.url===p.saveUrlValue).data.repeat_weekly,frequency==='weekly')
}
{
  const {p,ruta,resultados}=entorno()
  await p.startReview(false)
  await p.publish()
  p.closeDialog({currentTarget:{closest:()=>p.publishDialogTarget}})
  assert.equal(resultados.filter(x=>x.url===ruta.publishUrl).length,0)
  await p.publish()
  await Promise.all([p.publish(true),p.publish(true)])
  assert.equal(resultados.filter(x=>x.url===ruta.publishUrl).length,1)
  assert.equal(resultados.find(x=>x.url===ruta.publishUrl).data.review_key,'A')
}
{
  const {p,ruta,resultados}=entorno()
  ruta.proposal=propuesta('ready',31,[120,110])
  await p.startReview(true)
  await p.publish()
  assert.equal(p.publishDialogTarget.open,true)
  assert.equal(p.choice,'proposed')
  ruta.proposal=propuesta('ready',32,[110,120])
  await p.publish(true)
  assert.equal(resultados.filter(x=>x.url===ruta.publishUrl).length, 0)
  console.log('Propuesta revisada 31, después de cambiar a 32',resultados.filter(x=>x.url===ruta.publishUrl))
}
{
  const {p}=entorno()
  assert.equal(p.availableOrdersTarget.innerHTML.includes('Entrega fija'), false)
  await p.startReview(false)
  assert.equal(p.reviewTarget.querySelector('[data-review-next]').innerHTML.includes('Próxima hoja'), false)
}
{
  const {p}=entorno()
  p.workspace.today='2026-12-15'
  p.render()
  assert.equal(p.past, true)
  assert.equal(p.saveTarget.disabled, true)
  console.log('Prueba con reloj del 15/12, hoja del 14/12', {pasada:p.past,guardarDeshabilitado:p.saveTarget.disabled})
}
{
  const {p}=entorno()
  p.selectedIds=new Set(['10'])
  assert.equal(p.canOptimize(),false)
}
