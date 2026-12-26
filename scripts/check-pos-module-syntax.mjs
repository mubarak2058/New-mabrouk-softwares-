import{readFileSync,writeFileSync,unlinkSync}from"node:fs";
import{tmpdir}from"node:os";
import{join}from"node:path";
import{execFileSync}from"node:child_process";
const files=["auth.js","workspace.js","supabase.js"];
for(const file of files)execFileSync(process.execPath,["--check",file],{stdio:"inherit"});
const html=readFileSync("pos.html","utf8");
const matches=[...html.matchAll(/<script\\b(?=[^>]*\\btype=["']module["'])(?![^>]*\\bsrc=)[^>]*>([\\s\\S]*?)<\\/script>/gi)];
if(!matches.length)throw new Error("POS inline module script was not found.");
const temp=join(tmpdir(),"mabrouk-pos-inline-check.mjs");
try{writeFileSync(temp,matches.at(-1)[1]);execFileSync(process.execPath,["--check",temp],{stdio:"inherit"});console.log("PASS · POS inline module JavaScript syntax");}
finally{try{unlinkSync(temp)}catch{}}
console.log("PASS · Shared authentication and workspace modules JavaScript syntax");
