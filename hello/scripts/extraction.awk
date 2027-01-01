# Native schema 4 extraction. Source metadata is supplied outside the model result.
function extractSource(  j,s,m,line,raw,p) {
    m=q["medium"]
    if(m=="interview") {
        need("source"); s=q["source"]
        if(s!~/^S-/ || row[s,"status"]!="active" || row[s,"text"]=="" || !index(row[s,"text"],q["excerpt"])) error("Invalid interview source")
        return s
    }
    if(m!="chat") {
        if(length(materialHash)!=64) error("Missing original")
        if(q["quality"]=="personal") {
            if(m=="table" || m=="text") {
                p=ENVIRON["HELLO_MATERIAL"]
                while((getline line < p)>0) { sub(/\r$/,"",line); raw=raw line " " }
                close(p); gsub(/[\r\t]/," ",raw)
                if(!index(raw,q["excerpt"])) error("Excerpt mismatch")
            } else if(q["verified"]!="yes") error("Verify transcription first")
        }
    } else materialHash=""
    for(j=1;j<=count;j++) {
        s=ids[j]
        if(s!~/^S-/) continue
        if((materialHash!="" && row[s,"hash"]==materialHash) ||
           (materialHash=="" && row[s,"medium"]=="chat" && "x" row[s,"path"]=="x" q["locator"])) {
            if(row[s,"status"]!="active") error("Unavailable source")
            return s
        }
    }
    s="S-input-" pv
    remember(s)
    row[s,"at"]=now; row[s,"medium"]=m; row[s,"path"]=q["locator"]; row[s,"hash"]=materialHash
    row[s,"status"]="active"; row[s,"scope"]="private"; row[s,"sensitivity"]="high"
    if(reader) row[s,"recorded"]=pv+1
    return s
}
function sameSubject(x,y) {
    return ("x" row[x,"domain"]=="x" row[y,"domain"] && row[x,"type"]==row[y,"type"] &&
            "x" row[x,"title"]=="x" row[y,"title"] && row[x,"occurred"]==row[y,"occurred"])
}
function dispute(x,  j,y) {
    for(j=1;j<=count;j++) {
        y=ids[j]
        if(row[y,"status"]=="pending" && sameSubject(x,y) && "x" row[x,"text"]!="x" row[y,"text"]) return 1
    }
    return 0
}
function extractionPreview(x,  j,y,out,sep) {
    if(row[x,"domain"]=="") return ""
    for(j=1;j<=count;j++){
        y=ids[j]
        if(row[y,"status"]=="support" && row[y,"parent"]==x) {out=out sep record(y); sep=","}
    }
    return ",\"support\":[" out "],\"conflict\":" (dispute(x)?"true":"false")
}
function stageSpan(s,n,  v,k,field,a,parts,j,d,ev,day,y,peer,parts2,total) {
    for(k in q) {
        if(index(k,"candidates" SUBSEP n SUBSEP)!=1) continue
        split(k,parts,SUBSEP); field=parts[3]
        if(field!~/^(domain|subject|type|summary|evidence|occurred)$/ || (k in num) ||
           (field!="occurred" && q[k]!~/[^[:space:]]/)) error("Invalid field")
        a[field]=q[k]; total++
    }
    d=a["domain"]; ev=a["evidence"]; day=a["occurred"]
    if(total!=6 || !(d in allowedDomain) || a["type"]!~/^(fact|event|decision|belief|clue)$/ ||
       (day!="" && (!validDay(day) || !index(ev,day))) ||
       !index(q["excerpt"],ev) || !index(ev,a["summary"])) error("Invalid candidate or evidence")
    v="C-input-" pv "-" n
    if(tolower(v) in used) error("Identifier collision")
    row[v,"domain"]=d; row[v,"type"]=a["type"]; row[v,"title"]=a["subject"]
    row[v,"occurred"]=(day!="" ? day : "未知"); row[v,"text"]=a["summary"]
    row[v,"status"]="pending"
    if("equivalent" in q) {
        need("equivalent"); peer=q["equivalent"]
        if(batchSize!=1 || row[peer,"status"]!~/^(pending|accepted)$/ || !sameSubject(v,peer)) error("Invalid equivalence")
        row[v,"status"]="support"; row[v,"parent"]=peer
    }
    for(j=1;j<=count;j++) {
        y=ids[j]
        if(row[y,"status"]=="accepted" && "x" row[y,"title"]=="x" row[v,"title"] &&
           row[y,"entity"]~/^CL-/ && a["type"]~/^(fact|belief)$/) {
            split(row[y,"topic"],parts2,"/")
            if(("x" substr(parts2[1],1,2) "." substr(parts2[2],1,2))=="x" d || (reader && (row[y,"domain"]==d || domainOK(row[y,"topic"],d)))) {
                if("x" row[y,"text"]=="x" row[v,"text"] && row[y,"occurred"]==row[v,"occurred"]) {
                    row[v,"status"]="support"; row[v,"parent"]=y
                } else row[v,"related"]=y
            }
        }
        if(!sameSubject(v,y)) continue
        if(row[y,"source"]==s && ("x" row[y,"text"]=="x" row[v,"text"] || row[y,"status"]=="rejected" || row[row[y,"parent"],"status"]=="rejected")) return 0
        if(row[y,"status"]~/^(pending|accepted)$/ && "x" row[y,"text"]=="x" row[v,"text"]) {
            row[v,"status"]="support"; row[v,"parent"]=y
        }
    }
    remember(v); row[v,"at"]=now; row[v,"source"]=s; row[v,"evidence"]=ev
    row[v,"path"]=q["locator"]; row[v,"locator"]=q["locator"]; row[v,"scope"]="private"; row[v,"sensitivity"]="high"
    return 1
}
function extractBatch(  s,j,l,added) {
    need("medium locator quality")
    if(q["medium"]!~/^(interview|chat|image|document|text|table)$/ || q["quality"]!~/^(personal|general|unreadable)$/ ||
       batchSize<0 || (q["quality"]!="personal" && batchSize)) error("Invalid extraction")
    if(!batchSize && q["quality"]!="unreadable") result(",\"added\":0")
    if(q["quality"]!="unreadable") need("excerpt")
    s=extractSource()
    if(q["quality"]=="unreadable") {
        if(row[s,"gap"]!=q["locator"]) { row[s,"gap"]=q["locator"]; added++ }
    } else {
        while((getline l < matrixTemplate)>0) if(l~/^\| [0-9][0-9]\.[0-9][0-9] \| /) allowedDomain[substr(l,3,5)]=1
        close(matrixTemplate)
        for(j=1;j<=batchSize;j++) added+=stageSpan(s,j)
    }
    extra=",\"source\":" quote(s) ",\"added\":" (added+0)
    if(!added) result(extra)
}
function routeCandidate(v,e,s,t,  typ,parts,prefix) {
    if(row[row[v,"related"],"status"]=="accepted" && q["previous"]!=row[v,"related"]) error("Compare existing entry first")
    typ=row[v,"type"]; split(t,parts,"/")
    prefix=(typ=="event"?"E-":(typ=="decision"?"D-":"CL-"))
    if(row[v,"status"]!="pending" || row[v,"entity"]!="" || typ=="clue" ||
       row[v,"source"]!=s || "x" row[v,"text"]!="x" q["text"] || "x" row[v,"title"]!="x" q["title"] ||
       row[v,"occurred"]!=q["occurred"] || q["scope"]!="private" || q["sensitivity"]!="high" || dispute(v) ||
       index(e,prefix)!=1 || (prefix=="CL-" && (reader ? !domainOK(t,row[v,"domain"]) : (substr(parts[1],1,2) "." substr(parts[2],1,2))!=row[v,"domain"]))) error("Resolve or review extraction first")
}
function writeChecks(  path,j,v,notes,line,managed) {
    path="09-档案管理/02-审核与核实/未知与冲突.md"
    for(j=1;j<=count;j++) {
        v=ids[j]
        if(row[v,"gap"]!="" && row[v,"status"]=="active") notes=notes "- 无法读取 · " v " · " row[v,"gap"] "\n"
        if(row[v,"domain"]!="" && row[v,"status"]=="pending" && (dispute(v) || row[row[v,"related"],"status"]=="accepted"))
            notes=notes "- 待核实 · " v " · " row[v,"title"] " · " row[v,"occurred"] " · " row[v,"source"] " · " (row[v,"related"]!=""?"对照 " row[v,"related"]:"候选不一致") "\n"
    }
    if(reader) { if(notes!="" || flags!="" || statusFile in files) view(statusFile,notes flags); return }
    while((getline line < (root "/" path))>0) if(line=="<!-- hello:journal -->") managed=1
    close(root "/" path)
    if(notes!="" || managed) view(path,notes)
}
