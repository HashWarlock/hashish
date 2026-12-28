'use strict';

const nameOfDemo='hashish.example.release-journal.v1';
const root={type:'conversation',value:{id:1}};
const statusLine=document.querySelector('[role=status]');
const note=document.querySelector('#note');
const save=document.querySelector('#save');
const clear=document.querySelector('#clear');
let database;

async function refresh(message) {
  const {items}=await database.scanEntries({conversationId:1},20);
  const list=document.querySelector('ol');
  list.replaceChildren();
  for (const item of items) {
    const row=document.createElement('li');
    const label=document.createElement('small');
    label.textContent='Decision '+(item.id-1);
    row.append(label,document.createTextNode(item.data.text));
    list.append(row);
  }
  statusLine.textContent=items.length?message+' · Showing the latest '+items.length:'No saved decisions';
}

async function run(action) {
  save.disabled=clear.disabled=true;
  try {
    await action();
    save.disabled=clear.disabled=false;
  } catch {
    statusLine.textContent='Storage unavailable. Check your browser settings and reload.';
  }
}
async function openJournal() {
  database=await VroomIndexedDb.open(nameOfDemo);
  if (!await database.conversation(1)) {
    // A second tab may have created the same immutable conversation.
    await database.commit([[root]],()=>{});
    if (!await database.conversation(1)) throw Error('Cannot create journal');
  }
  await refresh('Restored');
}

document.querySelector('form').addEventListener('submit',event=>{
  event.preventDefault();
  const text=note.value.trim();
  if (!text||save.disabled) return;
  run(async()=>{
    const id=await database.mintId();
    const value={id,kind:'decision',conversationId:1,data:{text}};
    let sequence;
    const result=await database.commit([[{type:'entry',value}]],(_,seq)=>{sequence=seq;});
    if (result.kind!=='stored') throw result.refused;
    note.value='';
    await refresh('Saved at sequence '+sequence);
    note.focus();
  });
});
document.querySelector('#reload').addEventListener('click',()=>location.reload());
clear.addEventListener('click',()=>{
  if (!confirm('Delete all decisions from this local demo?')) return;
  run(async()=>{
    await database.close();
    await VroomIndexedDb.delete(nameOfDemo);
    await openJournal();
  });
});
run(openJournal);
