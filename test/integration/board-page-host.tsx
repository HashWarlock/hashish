// Narrow UI and page service adapters for the pinned Pi client.
import {useMemo,useState} from 'react';
export const context={},BACKGROUND_CONTEXT=context;
export const ids={thing:x=>x,workspace:x=>x};
export const arr=()=>({}),nullable=arr,num=arr,obj=arr,str=arr,union=arr,lit=arr,opt=arr,oneOf=arr,Caller={};
export const callerKeyOf=by=>by.kind+':'+(by.person??by.session);
let uuid=0;
export const uuidv7=()=>('00000000-0000-7000-8000-'+String(++uuid).padStart(12,'0'));
export const canvasWeb={pageSlot:(key,s)=>({key,...s})};
export const canvasPlugin={id:x=>x,messages:m=>({...m,message:k=>k})}, formatNumber=String;
export const useMessages=m=>({t:(k,...a)=>typeof m.en[k]==='function'?m.en[k](...a):m.en[k]});
export const useCommandKeys=()=>null,useCommand=()=>{},useEvents=()=>{},useRegistry=()=>'connected',PageConnection={};
export const useCollabText=()=>({kind:'loading'});
export function usePageSlot(slot){return useState(window.fixture && slot.key==='camera'?{x:0,y:0,zoom:1}:slot.initial)}
let showViewer;
export function bindViewer(fn){showViewer=fn}
export function useHeld(kind,params){
  return useMemo(()=>showViewer && kind.viewer ?
    {kind:'ready',held:{plain:{look:async data=>showViewer(params.tab,data),leave:async()=>null}}}:
    {kind:'loading'},[params]);
}
export function useAction(){
  return useMemo(()=>{const run=async f=>({kind:'done',value:await f(context)});
    return {run,overlap:run,pending:false};},[]);
}
export const SendToAgent=()=>null,ErrorLine=({text})=><b>{text}</b>,TextEditor=()=>null;
export const DrawIcon=()=>null,InkEraserIcon=DrawIcon,RedoIcon=DrawIcon,TitleIcon=DrawIcon,UndoIcon=DrawIcon,DeleteIcon=DrawIcon;
export const Button=({size,tone,variant,appearance,icon,iconStart,...props})=><button {...props}/>,IconButton=Button;
export function ConfirmSheet({act,onConfirm,onClose,data}){
  return <div {...data}><button data-things-confirm-go="" onClick={async()=>{await onConfirm(context);onClose()}}>{act}</button></div>;
}
