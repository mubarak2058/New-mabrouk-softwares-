import{readFileSync,writeFileSync,unlinkSync}from"node:fs";
import{tmpdir}from"node:os";
import{join}from"node:path";
import{execFileSync}from"node:child_process";
const html=readFileSync("pos.html","utf8");
const marker='<script type="module">';
const start=html.lastIndexOf(marker);
if(start<0)throw new Error("POS inline module script was not found.");
const bodyStart=start+marker.length,end=html.indexOf("</script>",bodyStart);
if(end<0)throw new Error("POS inline module closing tag was not found.");
const temp=join(tmpdir(),"mabrouk-pos-inline-check.mjs");
try{writeFileSync(temp,html.slice(bodyStart,end));execFileSync(process.execPath,["--check",temp],{stdio:"inherit"});console.log("PASS · POS inline module JavaScript syntax");}
finally{try{unlinkSync(temp)}catch{}}
for(const file of ["auth.js","workspace.js","supabase.js"])execFileSync(process.execPath,["--check",file],{stdio:"inherit"});
console.log("PASS · Shared authentication and workspace modules JavaScript syntax");
