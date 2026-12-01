// scan_go is a standalone AST reader. It imports no upstream code and executes no core.
package main

import (
 "bytes"
 "crypto/sha256"
 "encoding/json"
 "fmt"
 "go/ast"
 "go/parser"
 "go/printer"
 "go/token"
 "os"
 "path/filepath"
 "reflect"
 "sort"
 "strconv"
 "strings"
)

func expr(fs *token.FileSet, n ast.Node) string {
 if n == nil { return "" }
 var b bytes.Buffer
 _ = printer.Fprint(&b, fs, n)
 return b.String()
}

func main() {
 if len(os.Args)!=2 { panic("usage: scan-go upstream-directory") }
 root:=os.Args[1]
 paths:=[]string{}
 err:=filepath.WalkDir(root,func(p string,d os.DirEntry,e error)error {
  if e!=nil { return e }
  if !d.IsDir() && strings.HasSuffix(p,".go") && !strings.HasSuffix(filepath.Base(p),"_test.go") { paths=append(paths,p) }
  return nil
 })
 if err!=nil { panic(err) }
 sort.Strings(paths)
 files:=[]map[string]any{}
 for _,p:=range paths {
  fs:=token.NewFileSet()
  data,e:=os.ReadFile(p)
  if e!=nil { panic(e) }
  f,e:=parser.ParseFile(fs,p,data,parser.ParseComments|parser.AllErrors)
  if e!=nil { panic(e) }
  rel,_:=filepath.Rel(root,p)
  row:=map[string]any{"path":filepath.ToSlash(rel),"package":f.Name.Name,"sha256":fmt.Sprintf("%x",sha256.Sum256(data))}
  imports:=map[string]string{}
  for _,im:=range f.Imports {
   v,_:=strconv.Unquote(im.Path.Value)
   alias:=filepath.Base(v)
   if im.Name!=nil { alias=im.Name.Name }
   imports[alias]=v
  }
  row["imports"]=imports
  build:=[]string{}
  for _,cg:=range f.Comments { for _,c:=range cg.List { if strings.HasPrefix(c.Text,"//go:build") { build=append(build,strings.TrimSpace(strings.TrimPrefix(c.Text,"//go:build"))) } } }
  // Go also applies implicit GOOS/GOARCH suffix constraints without a directive.
  suffix:=strings.Split(strings.TrimSuffix(filepath.Base(p),".go"),"_")
  osTags:=map[string]bool{"aix":true,"android":true,"darwin":true,"dragonfly":true,"freebsd":true,"illumos":true,"ios":true,"js":true,"linux":true,"netbsd":true,"openbsd":true,"plan9":true,"solaris":true,"wasip1":true,"windows":true}
  archTags:=map[string]bool{"386":true,"amd64":true,"arm":true,"arm64":true,"loong64":true,"mips":true,"mipsle":true,"mips64":true,"mips64le":true,"ppc64":true,"ppc64le":true,"riscv64":true,"s390x":true,"wasm":true}
  if len(suffix)>1 {
   last:=suffix[len(suffix)-1]
   if osTags[last] { build=append(build,last) }
   if archTags[last] { build=append(build,last);if len(suffix)>2 && osTags[suffix[len(suffix)-2]] { build=append(build,suffix[len(suffix)-2]) } }
  }
  row["build_constraints"]=build
  types:=[]map[string]any{}
  constants:=[]map[string]any{}
  functions:=[]map[string]any{}
  for _,decl:=range f.Decls {
   if g,ok:=decl.(*ast.GenDecl);ok {
    for _,sp:=range g.Specs {
     if t,ok:=sp.(*ast.TypeSpec);ok {
      tr:=map[string]any{"name":t.Name.Name,"line":fs.Position(t.Pos()).Line,"end_line":fs.Position(t.End()).Line,"kind":"alias","expression":expr(fs,t.Type)}
      var fields *ast.FieldList
      if s,ok:=t.Type.(*ast.StructType);ok { tr["kind"]="struct";fields=s.Fields }
      if s,ok:=t.Type.(*ast.InterfaceType);ok { tr["kind"]="interface";fields=s.Methods }
      if fields!=nil {
       fr:=[]map[string]any{}
       for _,fi:=range fields.List {
        names:=[]string{}
        for _,n:=range fi.Names { names=append(names,n.Name) }
        tag:=""
        if fi.Tag!=nil { tag,_=strconv.Unquote(fi.Tag.Value) }
        tags:=map[string]string{}
        for _,k:=range []string{"json","jsonschema","enum","examples","deprecated","required","format"} { if v,ok:=reflect.StructTag(tag).Lookup(k);ok { tags[k]=v } }
        comment:=""
        if fi.Doc!=nil { comment+=fi.Doc.Text() };if fi.Comment!=nil { comment+=fi.Comment.Text() }
        fr=append(fr,map[string]any{"names":names,"type":expr(fs,fi.Type),"tags":tags,"raw_tag":tag,"embedded":len(names)==0,"line":fs.Position(fi.Pos()).Line,"comment":strings.TrimSpace(comment)})
       }
       tr["fields"]=fr
      }
      types=append(types,tr)
     }
     if v,ok:=sp.(*ast.ValueSpec);ok && g.Tok==token.CONST {
      vals:=[]string{};for _,v:=range v.Values { vals=append(vals,expr(fs,v)) }
      for _,n:=range v.Names { constants=append(constants,map[string]any{"name":n.Name,"values":vals,"line":fs.Position(v.Pos()).Line}) }
     }
    }
   }
   if fn,ok:=decl.(*ast.FuncDecl);ok {
    name:=fn.Name.Name;receiver:=""
    if fn.Recv!=nil { receiver=expr(fs,fn.Recv.List[0].Type) }
    calls:=[]map[string]any{};cases:=[]map[string]any{}
    // Full production trees include external/assembly function declarations.
    // A typed nil *ast.BlockStmt is not a safe ast.Node for Walk.
    if fn.Body != nil { ast.Inspect(fn.Body,func(n ast.Node)bool {
     if n==nil { return false }
     if c,ok:=n.(*ast.CallExpr);ok {
      fun:=expr(fs,c.Fun)
      if strings.Contains(fun,"Register") || strings.Contains(fun,"Registry") || strings.Contains(fun,"register") || strings.Contains(fun,"schema.") || strings.Contains(fun,"node.") || strings.Contains(fun,"builder.") || strings.Contains(fun,"registry.") {
       args:=[]string{};for _,a:=range c.Args { args=append(args,expr(fs,a)) }
       // Keep function literal argument as a source span rather than its body.
       for i,a:=range c.Args { if _,ok:=a.(*ast.FuncLit);ok { args[i]=fmt.Sprintf("func@%d-%d",fs.Position(a.Pos()).Line,fs.Position(a.End()).Line) } }
       calls=append(calls,map[string]any{"function":fun,"arguments":args,"line":fs.Position(c.Pos()).Line})
      }
     }
     if c,ok:=n.(*ast.CaseClause);ok { labels:=[]string{};for _,x:=range c.List { labels=append(labels,expr(fs,x)) };cases=append(cases,map[string]any{"labels":labels,"line":fs.Position(c.Pos()).Line}) }
     return true
    }) }
    if len(calls)>0 || len(cases)>0 || strings.Contains(name,"Schema") {
     functions=append(functions,map[string]any{"name":name,"receiver":receiver,"line":fs.Position(fn.Pos()).Line,"end_line":fs.Position(fn.End()).Line,"calls":calls,"cases":cases})
    }
   }
  }
  row["types"]=types;row["constants"]=constants;row["functions"]=functions
  files=append(files,row)
 }
 encoder:=json.NewEncoder(os.Stdout);encoder.SetIndent("","  ")
 if err:=encoder.Encode(map[string]any{"format_version":1,"parser":"Go standard library AST; no upstream execution","files":files});err!=nil { panic(err) }
}
