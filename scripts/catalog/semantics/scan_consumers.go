// Scan public Go syntax only. No upstream imports, execution, or type-checking.
package main

import (
 "bytes"
 "crypto/sha256"
 "encoding/hex"
 "encoding/json"
 "go/ast"
 "go/parser"
 "go/printer"
 "go/token"
 "os"
 "path/filepath"
 "sort"
 "strings"
)

type Hit struct {
 Path string `json:"path"`
 Line int `json:"line"`
 Function string `json:"function"`
 Parameter string `json:"parameter"`
 ParameterType string `json:"parameter_type"`
 Selector string `json:"selector"`
 Controls []Control `json:"controls"`
}
type Control struct { Line int `json:"line"`; Condition string `json:"condition"`; Arm string `json:"arm"` }
type File struct { Path string `json:"path"`; SHA256 string `json:"sha256"` }
type Result struct { Files []File `json:"files"`; Hits []Hit `json:"hits"` }
func render(fs *token.FileSet, n ast.Node) string { var b bytes.Buffer; printer.Fprint(&b,fs,n); return b.String() }
func main() {
 fs:=token.NewFileSet();result:=Result{}
 // Resolve local wrapper/receiver fields into option types without executing
 // or importing upstream packages. Conflicting declarations stay unresolved.
 wrappers:=map[string]map[string][]string{}
 for _,root:=range os.Args[1:] {
  err:=filepath.WalkDir(root,func(path string,d os.DirEntry,err error)error{
   if err!=nil{return err};if d.IsDir() || !strings.HasSuffix(path,".go") || strings.Contains(path,"_test"){return nil}
   file,err:=parser.ParseFile(fs,path,nil,0);if err!=nil{return err};rel,_:=filepath.Rel(root,path)
   for _,decl:=range file.Decls{general,ok:=decl.(*ast.GenDecl);if !ok{continue};for _,spec:=range general.Specs{
    typeSpec,ok:=spec.(*ast.TypeSpec);if !ok{continue};structure,ok:=typeSpec.Type.(*ast.StructType);if !ok{continue}
    key:=filepath.Dir(rel)+"|"+typeSpec.Name.Name;if wrappers[key]==nil{wrappers[key]=map[string][]string{}}
    for _,field:=range structure.Fields.List{for _,name:=range field.Names{wrappers[key][name.Name]=append(wrappers[key][name.Name],render(fs,field.Type))}}
   }};return nil
  });if err!=nil{panic(err)}
 }
 for _,root:=range os.Args[1:] {
  err:=filepath.WalkDir(root,func(path string,d os.DirEntry,err error) error {
   if err!=nil{return err};if d.IsDir() || !strings.HasSuffix(path,".go") || strings.Contains(path,"_test"){return nil}
   data,err:=os.ReadFile(path);if err!=nil{return err}
   file,err:=parser.ParseFile(fs,path,data,parser.ParseComments);if err!=nil{return err}
   rel,_:=filepath.Rel(root,path);hash:=sha256.Sum256(data);result.Files=append(result.Files,File{filepath.ToSlash(rel),hex.EncodeToString(hash[:])})
   for _,decl:=range file.Decls {
    fn,ok:=decl.(*ast.FuncDecl);if !ok || fn.Body==nil{continue}
    params:=map[string]string{}
    paramObjects:=map[string]*ast.Object{}
    for _,list:=range []*ast.FieldList{fn.Type.Params,fn.Recv} {
     if list==nil{continue};for _,field:=range list.List {for _,name:=range field.Names{params[name.Name]=render(fs,field.Type);paramObjects[name.Name]=name.Obj}}
    }
    ast.Inspect(fn.Body,func(n ast.Node) bool {
     selector,ok:=n.(*ast.SelectorExpr);if !ok{return true}
     expression:=render(fs,selector);name:=strings.Split(expression,".")[0]
     typeName,ok:=params[name];if !ok{return true}
     var root ast.Expr=selector
     for {parent,ok:=root.(*ast.SelectorExpr);if !ok{break};root=parent.X}
     identifier,ok:=root.(*ast.Ident)
     if !ok || identifier.Name!=name || identifier.Obj==nil || identifier.Obj!=paramObjects[name]{return true}
     if !strings.Contains(typeName,"option.") {
      parts:=strings.Split(expression,".");localType:=strings.TrimPrefix(typeName,"*")
      for _,part:=range parts[1:] {
       candidates:=wrappers[filepath.Dir(rel)+"|"+localType][part]
       unique:=map[string]bool{};for _,candidate:=range candidates{unique[candidate]=true}
       if len(unique)!=1{break};for candidate:=range unique{typeName=candidate}
       name+="."+part
       if strings.Contains(typeName,"option."){break}
       localType=strings.TrimPrefix(typeName,"*")
      }
     }
     if strings.Contains(typeName,"option.") {
      if expression==name{return true}
      controls:=[]Control{}
      ast.Inspect(fn.Body,func(node ast.Node)bool{
       branch,ok:=node.(*ast.IfStmt);if !ok{return true}
       if selector.Pos()>=branch.Body.Pos() && selector.End()<=branch.Body.End(){controls=append(controls,Control{fs.Position(branch.Pos()).Line,render(fs,branch.Cond),"then"})}
       if branch.Else!=nil && selector.Pos()>=branch.Else.Pos() && selector.End()<=branch.Else.End(){controls=append(controls,Control{fs.Position(branch.Pos()).Line,render(fs,branch.Cond),"else"})}
       return true
      })
      result.Hits=append(result.Hits,Hit{Path:filepath.ToSlash(rel),Line:fs.Position(selector.Pos()).Line,Function:fn.Name.Name,Parameter:name,ParameterType:typeName,Selector:expression,Controls:controls})
     }
     return true
    })
   }
   return nil
  });if err!=nil{panic(err)}
 }
 sort.Slice(result.Files,func(i,j int)bool{return result.Files[i].Path<result.Files[j].Path})
 sort.Slice(result.Hits,func(i,j int)bool{a,b:=result.Hits[i],result.Hits[j];if a.Path!=b.Path{return a.Path<b.Path};if a.Line!=b.Line{return a.Line<b.Line};return a.Selector<b.Selector})
 enc:=json.NewEncoder(os.Stdout);enc.SetIndent("","  ");if err:=enc.Encode(result);err!=nil{panic(err)}
}
