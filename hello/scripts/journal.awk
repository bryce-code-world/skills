# Used with layout4.awk. All payloads are plain data, never evaluated as code.
function quote(v,  s,i,c) {
    s="\""
    for(i=1;i<=length(v);i++){
        c=substr(v,i,1)
        if(c=="\"" || c=="\\") s=s "\\"
        s=s c
    }
    return s "\""
}
function need(fields,  names,i,n) {
    n=split(fields,names," ")
    for(i=1;i<=n;i++) if(q[names[i]] !~ /[^[:space:]]/ || names[i] in num) error("Invalid " names[i])
}
function remember(id,  i) {
    if(id !~ /^(C|S)-[a-zA-Z0-9_-]+$/ || (tolower(id) in used)) error("Invalid or duplicate ID")
    used[tolower(id)]=1; ids[++count]=id; row[id,"id"]=id
}
function record(id,  j,key,out,sep) {
    if(id=="") return "null"
    out="{"
    for(j=1;j<=nf;j++) {
        key=recordFields[j]
        if((id,key) in row && row[id,key]!="") {
            out=out sep quote(key) ":" quote(row[id,key])
            sep=","
        }
    }
    return out "}"
}
function result(extra) {
    print "{\"ok\":true,\"command\":\"journal\",\"op\":" quote(op) ",\"profile_version\":" pv ",\"progress_version\":" cv extra "}"
    exit
}
function pathOK(rel) {
    return rel!~ /(^\/|[:\\"[:cntrl:]]|(^|\/)\.\.?(\/|$)|[. ](\/|$))/
}
function change(rel,text,  dest) {
    if(!pathOK(rel)) error("Unsafe path")
    if(reader) {
        if(rel in staged) error("Duplicate page in transaction")
        staged[rel]=1
    }
    dest=stage "/" ++seq
    print text > dest; close(dest)
    print rel >> changes; close(changes)
}
function view(rel,body,  p,line,head) {
    p=root "/" rel
    while((getline line < p)>0 && line!="<!-- hello:journal -->") head=head line "\n"
    close(p)
    sub(/\n+$/,"",head)
    if(reader && !length(head)) head="# " pageName(rel) "\n\n" linkTo(rel,"首页.md","返回首页")
    if(reader) sub(/\n+$/,"",body)
    change(rel,head "\n\n<!-- hello:journal -->\n" body)
}
function legacy(id,p,  line,key,v) {
    if(p !~ /\.md$/) return
    if((getline line < p)>0 && line ~ /^---\r?$/){
        while((getline line < p)>0 && line !~ /^---\r?$/) {
            sub(/\r$/,"",line); sub(/^- /,"",line)
            if(line !~ /^[a-z_]+: *[^[:cntrl:]]+$/) continue
            key=line; sub(/:.*/,"",key); v=line; sub(/^[^:]+: */,"",v)
            if(key~/^((claim|decision|event|source|draft)_)?id$/) row[id,"legacy_id"]=v
            if(key=="status") row[id,"legacy_status"]=v
            if(key~/^source_refs?$/) row[id,"legacy_source"]=v
            if(key~/^allowed_uses?$/) row[id,"legacy_scope"]=v
            if(key=="sensitivity") row[id,"legacy_sensitivity"]=v
        }
    }
    close(p)
}
function migrate(  key,p,sep,map,rel,j,x,id,h,base,n,v) {
    map="{"; destinations="{"
    while((getline v < inventory)>0) {
        key=substr(v,66); h=substr(v,1,64)
        if(!pathOK(key)) error("Unsafe legacy path")
        orig[++n]=key; digest[key]=h
        base=key; sub(/^.*\//,"",base)
        target[key]=archive "S-legacy-" n "/" base
        destinations=destinations sep quote(key) ":" quote(target[key])
        map=map sep quote(key) ":" quote(h); sep=","
        if(op!="plan" && q["mapping",key]!=h) error("Legacy data changed")
    }
    close(inventory)
    if(op=="plan") result(",\"mapping\":" map "},\"destinations\":" destinations "}")
    if(n!=mapped || !n) error("Review migration plan first")
    if(op=="rollback") {
        if(pv!=2 || n!=count) error("Rollback conflict")
        for(j=1;j<=count;j++) {
            id=ids[j]; key=row[id,"original"]
            if(!(key in digest) || digest[key]!=row[id,"hash"]) error("Source mismatch")
            print row[id,"path"] "\t" digest[key] >> deletes; close(deletes)
            delete ids[j]
        }
        count=0
        return
    }
    if(pv!=1 || count) error("Use a new isolated profile")
    for(j=1;j<=n;j++) {
        key=orig[j]; id="S-legacy-" j
        remember(id)
        rel=target[key]
        row[id,"original"]=key; row[id,"path"]=rel; row[id,"at"]=now
        row[id,"hash"]=digest[key]; row[id,"scope"]="private"
        row[id,"sensitivity"]="high"; row[id,"status"]="pending"
        legacy(id,old "/" key)
        print rel "\t" digest[key] "\t" key >> copies; close(copies)
    }
}
function charCount(v) {
    # In the C locale count only UTF-8 leading bytes.
    gsub(/[\200-\277]/,"",v)
    return length(v)
}
function entityPath(e,t,title,  j) {
    if(e~/^CL-/) {
        if(t!~/^0[123]-/ || !(("paths",t "/") in data)) error("Invalid topic")
        for(j in data) if(index(j,"paths" SUBSEP t "/")==1 && j!="paths" SUBSEP t "/") error("Nonterminal topic")
    } else {
        if((e~/^E-/ && t!~/^04-人生经历\/02-重要事件\//) || (e~/^D-/ && t!~/^04-人生经历\/03-重要决策\//) ||
           t!~/^04-人生经历\/[^/]+\/([0-9][0-9][0-9][0-9]|年份待核实)$/) error("Invalid event or decision")
    }
    return t "/" e "-" title ".md"
}
function propose(  id,s,t,e,p,prev,i,n,keys) {
    need("id entity topic source title previous occurred")
    id=q["id"]; s=q["source"]; t=q["topic"]; e=q["entity"]
    if(s !~ /^S-/ || row[s,"status"] !~ /^(active|pending)$/ ||
       (row[s,"scope"]!="context" && q["scope"]=="context") ||
       level[row[s,"sensitivity"]]>level[q["sensitivity"]]) error("Invalid source or permission")
    if(id !~ /^C-/ || e !~ /^(CL|D|E)-[a-zA-Z0-9_-]+$/ ||
       q["title"] ~ /[\/\\:*?"<>|]/ || charCount(q["title"])>60) error("Invalid ID or title")
    p=(reader?readerPath(e,t,q["title"],q["occurred"],q["previous"]):entityPath(e,t,q["title"])); prev=active[e]
    if(prev!="") {
        if(q["previous"]!=prev) error("Stale correction")
        if(p!=row[prev,"path"]) checkYearCorrection(q["kind"],e,q["title"],q["occurred"],t,prev,p)
    } else if(q["previous"]!="new" || (!reader && (p in files)) || retired[e]) error("Identifier in use")
    if(row[id,"domain"]!="") routeCandidate(id,e,s,t)
    else {
        if(row[s,"medium"]!="") error("Use the extracted candidate ID")
        remember(id)
    }
    row[id,"path"]=p; row[id,"status"]="pending"; row[id,"at"]=now
    n=split("id entity topic source title previous occurred scope sensitivity text",keys," ")
    for(i=1;i<=n;i++) row[id,keys[i]]=q[keys[i]]
    if(reader) readerFields(id,t)
    historyProposal(id,prev)
}
function save(  i,x,sep,all,line,inbox,sources,overview,timeline,l,body,path,k,dirty,info) {
    if(op~/^(accept|withdraw|propose|extract|reject|defer)$/) matrix()
    if(reader && ns && (studyAction || op~/^(accept|withdraw|refresh)$/)) studySave()
    if(reader) readerViews()
    all="{"
    for(i=1;i<=count;i++) {
        x=ids[i]
        if(reader && (hydrated[x] || row[x,"status"]~/^(accepted|historical)$/ || (row[x,"session"]!="" && row[x,"status"]=="active"))) delete row[x,"text"]
        if(reader && op=="withdraw" && (row[x,"source"]==id || x==id || row[x,"entity"]==id) && row[x,"status"]=="withdrawn") {
            delete row[x,"text"]; delete row[x,"prompt"]; delete row[x,"question"]
            delete row[x,"outcome"]; delete row[x,"evidence"]; delete row[x,"cause"]
        }
        all=all sep quote(x) ":" record(x); sep=","
        if(reader) continue
        line="- " x " · " row[x,"path"] "\n"
        if(row[x,"status"]=="pending") inbox=inbox substr(line,1,length(line)-1) (row[x,"domain"]!="" && row[x,"text"]!="" ? " · " row[x,"text"] : "") "\n"
        if(x~/^S-/) sources=sources "- " x " · " row[x,"path"] " · " row[x,"status"] " · " row[x,"scope"] "\n"
        if(row[x,"status"]~/^(accepted|historical)$/ && row[x,"origin"]!="") addEvent(x,"- " x " · " row[x,"entity"] " · " row[x,"text"] "\n")
        if(row[x,"status"]=="accepted") {
            if(row[x,"entity"]~/^CL-/) overview=overview substr(line,1,length(line)-1) " · " row[x,"text"] " · 起始 " row[x,"occurred"] "\n"
            else addEvent(x,line)
        }
    }
    if(invalidCount) for(path in files) if((!reader && path~/^08-应用成果\/.+\/说明\.md$/) || (reader && path~/^11-应用成果\/.+\/说明\.md$/)) {
        body=""; dirty=0; l=root "/" path
        while((getline line < l)>0) {
            for(k in invalid) if(line ~ ("(^|[^a-zA-Z0-9_-])" k "([^a-zA-Z0-9_-]|$)")) dirty=1
            body=body line "\n"
        }
        close(l)
        if(dirty) change(path,"# 已失效 · " now "\n" body)
    }
    if(!reader) {
    for(i=1;i<=eventCount;i++) timeline=timeline "- " events[i]
    if(op=="accept" || op=="withdraw") personalChanges()
    if(op~/^(extract|withdraw|reject|accept)$/) writeChecks()
    view(inboxFile,inbox); view(sourceFile,sources)
    if(op=="accept" || op=="withdraw") { view("个人全景档案.md",overview); view("人生时间线.md",timeline) }
    }
    change(review,all "}")
    l=root "/" logFile; body=""
    while((getline line < l)>0) body=body line "\n"
    close(l)
    pv++
    change(logFile,body "\n- " now " · v" pv " · " op (id!=""?" " id:"") (reason!=""?" " reason:""))
    info="{\"schema_version\":" layoutVersion ",\"package_id\":" quote(pkg) ",\"subject_id\":" quote(subid) ",\"capture_mode\":" quote(capture)
    change(state,info ",\"profile_version\":" pv ",\"progress_version\":" cv ",\"question\":" quote(question) ",\"focus\":" quote(focus) ",\"streak\":" (streak+0) "}")
    result(extra)
}
BEGIN {
    matrixPath="09-档案管理/01-访谈与回访/主题覆盖矩阵.md"
    review="09-档案管理/02-审核与核实/候选处置索引.json"
    inboxFile="09-档案管理/02-审核与核实/待确认信息.md"
    progressFile="09-档案管理/01-访谈与回访/访谈进度.md"
    sourceFile="09-档案管理/03-来源与权限/资料索引.md"
    logFile="09-档案管理/03-来源与权限/档案更新日志.md"
    state="09-档案管理/04-资料包管理/state.json"
    reader=(layoutVersion==5)
    if(reader) readerSetup()
    changes=work "/changes"; inventory=work "/inventory"
    copies=work "/copies"; deletes=work "/deletes"
    load(request); batchSize=arraySize
    for(k in data) { q[k]=data[k]; if(index(k,"mapping" SUBSEP)==1) mapped++ }
    for(k in numeric) num[k]=1
    op=q["op"]; id=q["id"]
    load(root "/" state); question=data["question"]; focus=data["focus"]; streak=data["streak"]+0
    load(root "/" review)
    nf=split("id path at status sensitivity scope entity source topic title text previous occurred medium gap domain type evidence locator parent related kind origin cause until confirmed reason question focus original hash legacy_id legacy_status legacy_scope legacy_source legacy_sensitivity session turn subject prompt speaker phase due occurrence recorded outcome",recordFields," ")
    for(i=1;i<=nkeys;i++) {
        k=keys[i]
        if(split(k,part,SUBSEP)==1) remember(k)
        else row[k]=data[k]
    }
    for(i=1;i<=count;i++){
        x=ids[i]; e=row[x,"entity"]
        if(row[x,"id"]!=x) error("Invalid record")
        if(row[x,"status"]=="accepted") active[e]=x
        if(row[x,"status"]=="withdrawn") retired[e]=1
        if(row[x,"status"]=="pending"){ pendingList=pendingList comma quote(x); comma="," }
    }
    while((getline l < hashPath)>0) files[substr(l,66)]=substr(l,1,64)
    close(hashPath)
    if(reader) for(i=1;i<=count;i++){
        x=ids[i]
        if(row[x,"status"]~/^(accepted|historical)$/ || (row[x,"session"]!="" && row[x,"status"]=="active")) hydrate(x)
    }
    if(op=="asof") stateOnDay()
    if(op=="coverage") matrix()
    if(op=="resume") result(pace() ",\"pending\":[" pendingList "],\"question\":" quote(question))
    if(op=="preview") {
        if(row[id,"status"]!="pending") error("Not pending")
        result(",\"review\":" quote(files[review] "-" id) ",\"before\":" record(active[row[id,"entity"]]) ",\"after\":" record(id) extractionPreview(id))
    }
    if(op=="context") {
        x=active[id]; s=row[x,"source"]
        if(x=="" || row[x,"scope"]!="context" || row[s,"status"]!="active") error("Not authorized")
        result(",\"text\":" quote(row[x,"text"]) ",\"source\":" quote(s))
    }
    load(schema); if(!reader) historyPath=data["change_log"]
    level["low"]=1; level["medium"]=2; level["high"]=3
    if(op=="turn" || op=="propose") {
        need("text scope sensitivity")
        if(q["scope"]!~/^(private|context)$/ || !(q["sensitivity"] in level)) error("Invalid permission")
    }
    if(op=="turn") {
        need("session turn question")
        if("focus" in q) checkFocus(q["focus"])
        if(q["session"]!~/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9]+$/ || q["turn"]!~/^T-[0-9]+$/) error("Invalid turn")
        id="S-" q["session"] "-" q["turn"]
        extra=",\"source\":" quote(id)
        split("text scope sensitivity question focus",props," ")
        if(reader && q["prompt"]!="") need("prompt")
        if(tolower(id) in used) {
            if(reader && (row[id,"status"]!="active" || (q["subject"]!="" && q["subject"]!=row[id,"subject"]) || q["prompt"]!=row[id,"prompt"])) error("Turn conflict")
            for(i in props) if(("x" row[id,props[i]])!=("x" q[props[i]])) error("Turn conflict")
            result(extra)
        }
    }
    if(op!="plan" && (q["version"]!=pv || q["progress"]!=cv)) error("Version conflict")
    if(op=="revisit") matrix()
    if(op=="brief" || op=="reflection") brief()
    studyAction=(reader && op~/^(explore|reflect|rule|revise|predict|reveal|assess)$/)
    if(studyAction || (reader && op~/^(accept|withdraw|refresh)$/)) studyLoad()
    if(studyAction) studyEdit()
    else if(reader && (op=="original" || op=="output")) readerAttachment()
    else if(op=="turn") {
        p="06-访谈记录/" substr(q["session"],1,4) "/" q["session"] "/" q["turn"] ".md"
        if(reader) p=turnPath()
        else if(p in files) error("Turn exists")
        remember(id)
        for(i in props) row[id,props[i]]=q[props[i]]
        row[id,"at"]=now; row[id,"status"]="active"; row[id,"path"]=p
        if(reader) {
            row[id,"session"]=q["session"]; row[id,"turn"]=q["turn"]; row[id,"recorded"]=pv+1
            row[id,"subject"]=(q["subject"]!=""?q["subject"]:"访谈"); row[id,"prompt"]=q["prompt"]
            dirtyPage[p]=1
        } else change(p,"# " id "\n\n" q["text"])
        cursor(q["focus"],q["question"])
    } else if(op=="extract") extractBatch()
    else if(op=="propose") propose()
    else if(op=="mark" || (reader && op=="refresh")) matrix()
    else if(op=="pause") cursor("","")
    else if(op=="explore" || op=="reflect") explore()
    else if(op~/^(plan|import|rollback)$/) migrate()
    else if(op=="skip" || op=="reject") {
        if(row[id,"status"]!="pending") error("Not pending")
        if(op=="skip") result("")
        need("reason"); reason=q["reason"]; row[id,"reason"]=reason; row[id,"status"]="rejected"
    } else if(op=="accept") {
        if(q["review"]!=files[review] "-" id) error("Preview this revision first")
        e=row[id,"entity"]; prior=active[e]; s=row[id,"source"]; p=row[id,"path"]
        if(e=="" || row[id,"status"]!="pending" || row[id,"previous"]!=q["previous"] || row[s,"status"]!~/^(pending|active)$/) error("Review required")
        if(row[id,"domain"]!="" && dispute(id)) error("Resolve conflict first")
        if(p!=(reader?readerPath(e,row[id,"topic"],row[id,"title"],row[id,"occurred"],row[id,"previous"]):entityPath(e,row[id,"topic"],row[id,"title"]))) error("Topic changed. Review a new proposal.")
        if(prior!=""){
            if(prior!=q["previous"]) error("Stale correction")
            if(p!=row[prior,"path"]) {
                checkYearCorrection(row[id,"kind"],e,row[id,"title"],row[id,"occurred"],row[id,"topic"],prior,p)
                if(reader) dirtyPage[row[prior,"path"]]=1
                else change(row[prior,"path"],"# " e " 年份已更正 · " now)
            }
            closePrevious(id,prior); invalid[e]=1; invalidCount++
        } else if(q["previous"]!="new" || (!reader && p in files) || (reader && retired[e])) error("Entity conflict")
        row[s,"status"]="active"; row[id,"status"]="accepted"; row[id,"confirmed"]=now
        body="# " e " " row[id,"title"] "\n\n" row[id,"text"] "\n\n" row[id,"topic"] " · " row[id,"occurred"] " · " s " · " id
        if(reader) dirtyPage[p]=1
        else change(p,body "\n讲述 " row[s,"at"] " · 确认 " now " · " row[id,"sensitivity"] " · " row[id,"scope"])
    } else if(op=="withdraw") {
        need("id reason"); reason=q["reason"]
        if(id~/^S-/ && row[id,"status"]~/^(active|pending)$/) {
            if(reader && row[id,"session"]!="") dirtyPage[row[id,"path"]]=1
            row[id,"status"]="withdrawn"; row[id,"reason"]=reason; invalid[id]=1; invalidCount++
        } else if(!active[id]) error("Unknown active record")
        for(i=1;i<=count;i++){
            x=ids[i]; e=row[x,"entity"]
            if(row[x,"domain"]!="" && row[x,"source"]==id && row[x,"status"]~/^(pending|support)$/) row[x,"status"]="withdrawn"
            if(!e || (e!=id && row[x,"source"]!=id)) continue
            if(row[x,"status"]=="accepted") {
                invalid[e]=1; invalidCount++
                if(!reader) change(row[x,"path"],"# " e " 已撤回 · " now)
            }
            if(reader && row[x,"status"]~/^(accepted|historical)$/) dirtyPage[row[x,"path"]]=1
            if(row[x,"status"]~/^(accepted|pending|historical)$/) row[x,"status"]="withdrawn"
        }
        cursor("","")
        if(id~/^S-/) closeComparisons()
    } else error("Unknown operation")
    save()
}
