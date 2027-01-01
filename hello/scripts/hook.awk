# Read native JSON envelopes without evaluating host or model data as shell.
function require(ok) { if (!ok) exit 1 }
function space() { sub(/^[ \r\n\t]+/,"",buf) }
function consume(c) { space(); require(substr(buf,1,1)==c); buf=substr(buf,2); space() }
function quoted(   s) {
    require(match(buf,/^"([^"\\[:cntrl:]]|\\(["\\\/bfnrt]|u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]))*"/))
    s=substr(buf,1,RLENGTH); buf=substr(buf,RLENGTH+1)
    return s
}
function value(path,depth,   orig,c,k,end,n) {
    require(depth<24)
    space(); orig=buf; c=substr(buf,1,1)
    if (c=="{" || c=="[") {
        end=(c=="{"?"}":"]"); consume(c)
        if (substr(buf,1,1)!=end) {
            while (1) {
                if (c=="{") {
                    k=quoted(); require(k !~ /\\/)
                    k=substr(k,2,length(k)-2); consume(":")
                } else k=n
                require(!((path SUBSEP k) in raw))
                value(path SUBSEP k,depth+1); n++; space()
                if (substr(buf,1,1)==end) break
                consume(",")
            }
        }
        size[path]=n+0
        require(substr(buf,1,1)==end); buf=substr(buf,2)
    } else if (c=="\"") quoted()
    else {
        require(match(buf,/^(true|false|null|-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?)/))
        buf=substr(buf,RLENGTH+1)
    }
    raw[path]=substr(orig,1,length(orig)-length(buf))
}
function parse(src,   i) {
    for (i in raw) delete raw[i]
    for (i in size) delete size[i]
    buf=src; space(); require(substr(buf,1,1)=="{")
    value("",0); space(); require(!length(buf))
}
function field(k,   s) {
    s=raw[SUBSEP k]
    if (!length(s)) return ""
    require(substr(s,1,1)=="\"" && s !~ /\\/)
    return substr(s,2,length(s)-2)
}
function encode(s,   i,c,out) {
    for (i=1;i<=length(s);i++) {
        c=substr(s,i,1)
        out=out (c=="\"" || c=="\\"?"\\":"") c
    }
    return "\"" out "\""
}
function readfile(f,   r,line) {
    while ((getline line < f)>0) r=r line "\n"
    close(f); return r
}
function grant() {
    parse(readfile(dir "/grant.json"))
    require(field("host")==host && field("state")=="enabled" && field("origin")=="personal" &&
        field("transport")=="local-isolated" && field("excluded")=="no" &&
        field("revision")~/^[a-zA-Z0-9_-]+$/)
    cli=field("cli"); root=field("root"); sid=field("session"); cwd=field("cwd")
    pkg=field("package_id"); subject=field("subject_id")
    require(cli~/^\// && root~/^\// && cwd~/^\// && sid~/^[a-zA-Z0-9_-]+$/ && length(sid)<=100 && pkg && subject)
    dispatch=field("dispatch")
    limit=raw[SUBSEP "timeout"]; if(limit!~/^([1-9]|[12][0-9]|30)$/) limit=15
    parse(readfile(app "/.hello/config.json"))
    require(field("profile_root")==root && field("package_id")==pkg && field("subject_id")==subject)
}
function event(   kind,id,turn,txt) {
    require(field("cwd")==cwd && !field("agent_id") && !field("agent_type") && !field("agentId") &&
        (!field("role") || field("role")=="user") && (!field("source") || field("source")=="user"))
    if (host=="agy") {
        kind=field("hookEventName"); id=field("conversationId")
        require("x" id=="x" field("rootConversationId"))
        txt=raw[SUBSEP "lastUserInput"]
        if (kind=="PreInvocation") {
            turn=raw[SUBSEP "initialNumSteps"]
            require(raw[SUBSEP "invocationNum"]=="0" && turn~/^[0-9]+$/)
            kind="UserPromptSubmit"
        } else if (kind=="Stop") {
            require(raw[SUBSEP "executionNum"]=="0" && raw[SUBSEP "fullyIdle"]=="true" &&
                field("terminationReason")=="NO_TOOL_CALL" && raw[SUBSEP "continuationActive"]=="false" && txt==approved)
            turn="active"
        } else require(kind!="UserPromptSubmit")
    } else {
        kind=field("hook_event_name"); id=field("session_id")
        turn=field(host=="codex"?"turn_id":"prompt_id")
        txt=raw[SUBSEP "prompt"]
        if (kind=="Stop") require(raw[SUBSEP "stop_hook_active"]=="false")
    }
    require("x" id=="x" sid)
    if (kind=="Interrupt" || kind=="StopFailure" || (kind=="UserPromptSubmit" && txt!=approved)) print "cancel",sid
    else {
        require((kind=="Stop" || kind=="UserPromptSubmit") && turn~/^[a-zA-Z0-9_-]+$/ && length(turn)<=100)
        print kind,sid,turn
    }
}
function request(   p,a) {
    p=""
    if (host!="codex") {
        require(field(host=="agy"?"event":"type")=="result" && raw[SUBSEP "is_error"]!="true")
        p=SUBSEP "structured_output"
    }
    a=p SUBSEP "candidates"
    require(size[p]==1 && substr(raw[a],1,1)=="[" && size[a]<=32)
    if (!size[a]) exit
    printf "{\"op\":\"extract\",\"version\":%d,\"progress\":%d,\"medium\":\"chat\",\"quality\":\"personal\",\"locator\":\"%s\",\"excerpt\":%s,\"candidates\":%s}\n",pv,pr,locator,approved,raw[a]
}
BEGIN {
    if (mode=="registration") {
        require(app !~ /['\r\n]/ && dir !~ /['\r\n]/)
        cmd=encode("sh '" app "/scripts/hook.sh' " host " '" dir "' managed")
        n=split(host=="agy"?"PreInvocation Stop":(host=="claude"?"UserPromptSubmit Stop StopFailure":"UserPromptSubmit Stop Interrupt"),ev," ")
        printf "{\"hooks\":{"
        for(j=1;j<=n;j++) printf "%s\"%s\":[{\"hooks\":[{\"type\":\"command\",\"command\":%s}]}]",(j==1?"":","),ev[j],cmd
        print "}}"; exit
    }
    grant()
    if (mode=="pending") {
        current=readfile(root "/_档案管理/系统/资料包/候选处置索引.json")
        older=readfile(root "/09-档案管理/02-审核与核实/候选处置索引.json")
        require((current!="") != (older!=""))
        parse(current!=""?current:older)
        for(k in raw) if(split(k,path,SUBSEP)==3 && path[3]=="status" && raw[k]=="\"pending\"") total++
        print total+0; exit
    }
    if (mode=="config") {
        print cli; print root; print sid
        print dispatch=="manual"?"manual":"async"
        print limit; exit
    }
    # Read the pipe as awk's main input. Closing /dev/stdin can crash mawk.
    while ((getline line)>0) input=input line "\n"
    if (mode=="status") {
        parse(input)
        require(raw[SUBSEP "ok"]=="true" && field("package_id")==pkg && field("subject_id")==subject &&
            field("root")==root && field("capture_mode")~/^(prompt|auto-stage)$/)
        print raw[SUBSEP "profile_version"],raw[SUBSEP "progress_version"]; exit
    }
    if (mode=="event") parse(input)
    f=dir "/approved.txt"
    require((getline line < f)==1 && line~/[^[:space:]]/ && line!~/[[:cntrl:]]/ && (getline more < f)==0)
    close(f); approved=encode(line)
    if (mode=="event") event()
    else if (mode=="request") { parse(input); request() }
    else if (mode=="message") {
        n=split(input,lines,"\n")
        for (j=1;j<=n;j++) {
            if (lines[j]~/^\| [0-9][0-9]\.[0-9][0-9] /) domains++
            msg=msg encode(lines[j]) "\\n"
        }
        require(domains==31)
        if (host=="agy") {
            msg=""
            for (j=1;j<=n;j++) msg=msg substr(encode(lines[j]),2,length(encode(lines[j]))-2) "\\n"
            print "{\"event\":\"user\",\"message\":{\"content\":\"" msg "材料 " substr(encode(approved),2) "}}"
        } else print input "材料 " approved
    }
}
