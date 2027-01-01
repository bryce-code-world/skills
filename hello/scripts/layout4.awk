# Portable reader for Hello's UTF-8 JSON objects (strings, nonnegative integers,
# nested dictionaries). No evaluation of values as shell commands.
function error(msg) { print msg > "/dev/stderr"; exit 1 }
function trim() { sub(/^[ \t\r\n]+/, "", json) }
function take(s) {
    trim()
    if (substr(json,1,1) != s) error("Invalid JSON: " file)
    json=substr(json,2)
}
function string(   s,c) {
    trim()
    # Most profile fields need no unescaping. Avoid copying a large index once per byte.
    if (match(json,/^"[^"\\[:cntrl:]]*"/)) {
        s=substr(json,2,RLENGTH-2)
        json=substr(json,RLENGTH+1)
        return s
    }
    take("\"")
    while (length(json)) {
        c=substr(json,1,1); json=substr(json,2)
        if (c=="\"") return s
        if (c=="\\") {
            c=substr(json,1,1); json=substr(json,2)
            if (c!="\\" && c!="\"" && c!="/") error("Unsupported escape: " file)
        }
        if (c ~ /[[:cntrl:]]/) error("Control character: " file)
        s=s c
    }
    error("Unterminated string: " file)
}
function object(prefix,  k,v) {
    take("{"); trim()
    if (substr(json,1,1)=="}") {take("}");return}
    while (1) {
        k=prefix string()
        if (k in data) error("Duplicate JSON key: " file)
        keys[++nkeys]=k
        take(":"); trim()
        if (k=="candidates" && substr(json,1,1)=="[") {
            take("["); trim(); arraySize=0
            if (substr(json,1,1)!="]") {
                while (1) {
                    if (++arraySize>32) error("Too many candidates")
                    object("candidates" SUBSEP arraySize SUBSEP)
                    trim()
                    if (substr(json,1,1)=="]") break
                    take(",")
                }
            }
            take("]"); data[k]=arraySize
        } else if (substr(json,1,1)=="{") {
            if (prefix!="") error("Unexpected nesting: " file)
            data[k]=""; object(k SUBSEP)
        } else if (substr(json,1,1)=="\"") data[k]=string()
        else if (match(json,/^(0|[1-9][0-9]*)/)) {
            data[k]=substr(json,1,RLENGTH); json=substr(json,RLENGTH+1)
            numeric[k]=1
        } else error("Invalid value: " file)
        trim()
        if (substr(json,1,1)=="}") {take("}");return}
        take(",")
    }
}
function load(path,  line) {
    file=path; json=""; nkeys=0; arraySize=-1
    for (k in data) delete data[k]
    for (k in numeric) delete numeric[k]
    while ((getline line < file)>0) json=json line "\n"
    close(file); object(""); trim()
    if (length(json)) error("Trailing JSON data: " file)
}
function rule(path,   extra) {
    gsub(/\./,"[.]",path)
    gsub(/<(年|建立年)>/,"([0-9][0-9][0-9][0-9]|年份待核实)",path)
    gsub(/<年份>/,"([0-9][0-9][0-9][0-9]|年份待核实)",path)
    gsub(/<序号>/,"[0-9]+",path)
    # Byte-oriented awk does not include Chinese letters in [:alnum:].
    # Match complete UTF-8 sequences for U+4E00..U+9FFF, not arbitrary high bytes.
    if (length("中")==3) extra="|\344[\270-\277][\200-\277]|[\345-\351][\200-\277][\200-\277]"
    gsub(/<会话编号>/,"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]([[:alnum:]_.-]" extra ")*",path)
    gsub(/<轮次编号>/,"([[:alnum:]_-]" extra ")+",path)
    gsub(/<[^>]+>/,"[^/<>]+",path)
    return "^" path "$"
}
function layout(   i,j,p,s,m,count,parts,x,terminal) {
    load(schema)
    if (data["schema_version"]!=layoutVersion) error("Invalid directory schema")
    for (i=1;i<=nkeys;i++) {
        if (index(keys[i],"paths" SUBSEP)!=1) continue
        p=substr(keys[i],7)
        if (p ~ /(^\/|\\|:|(^|\/)\.\.(\/|$))/) error("Invalid schema path")
        paths[++total]=p
        s=p; sub(/[^/]+\/?$/,"",s); parent[s]=1
    }
    for (i=1;i<=total;i++) {
        p=paths[i]
        if (layoutVersion==5 && (("required",p) in data)) {
            required[p]=1
            if (mode=="templates") print p "\t" data["required",p]
        }
        if (layoutVersion==4 && p != data["change_log"] && p !~ /</ && (p ~ /^[^/]+\/$/ || p !~ /\/$/)) {
            required[p]=1
            if (mode=="templates") print p "\t" data["paths",p]
        }
        if (layoutVersion==4 && p ~ /\/$/ && !(p in parent) && p !~ /^09-/) {
            for (s in data) if (index(s,"suffixes" SUBSEP)==1 && index(p,substr(s,10))==1) p=p data[s]
            p=p "<文件>"
        }
        count=split(p,parts,"/"); x=""
        for (j=1;j<=count && parts[j]!="";j++) {
            x=x parts[j] (j<count?"/":"")
            if (index(x,"<")) patterns[rule(x)]=1
            else allowed[x]=1
        }
    }
    if (total<9) error("Incomplete directory schema")
}
BEGIN {
    if (!layoutVersion) layoutVersion=4
    if (mode=="journal") { }
    else if (mode=="templates" || mode=="paths") {
        layout()
        if (mode=="templates") exit
    } else {
        load(ARGV[1]); ARGV[1]=""
        if (mode=="compare") {
            if (!numeric["schema_version"] || data["schema_version"]!=layoutVersion || !("files" in data)) error("Invalid index: " file)
            for (k in data) if (index(k,"files" SUBSEP)==1) indexHashes[substr(k,7)]=data[k]
            if (redo!="") {
                if ((getline owner < redo)<=0) error("Invalid recovery plan")
                while ((getline planLine < redo)>0) {
                    if (split(planLine,planParts,"\t")!=3) error("Invalid recovery record")
                    if (planParts[2]=="-") delete indexHashes[planParts[3]]
                    else indexHashes[planParts[3]]=planParts[2]
                }
                close(redo)
            }
        } else if (mode=="get") {
            m=split(fields,items," ")
            for (i=1;i<=m;i++) {
                k=items[i]
                if (!(k in data) || data[k]=="" || ((k ~ /_version$/) != (k in numeric))) error("Invalid " k ": " file)
                print data[k]
            }
            exit
        } else exit
    }
}
mode=="paths" {
    if (layoutVersion==5 && ($0 ~ /(^\/|\/\/|[:\\"<>|?*[:cntrl:]]|(^|\/)\.\.?($|\/)|[. ]($|\/))/ || tolower($0) ~ /(^|\/)(con|prn|aux|nul|com[0-9]|lpt[0-9])([.]|\/|$)/)) error("Unsafe profile path")
    if ($0 in required) delete required[$0]
    if ($0 in allowed) next
    for (r in patterns) if ($0 ~ r) next
    error("Unknown path: " $0)
}
mode=="compare" {
    path=substr($0,66)
    if (indexHashes[path]!=substr($0,1,64)) error("Index mismatch: " path)
    delete indexHashes[path]
}
END {
    if (mode=="paths") for (p in required) error("Missing: " p)
    if (mode=="compare") for (p in indexHashes) error("Missing: " p)
}
