package managedfile

import (
 "context"
 "errors"
 "net/http"
 "time"

 "github.com/sagernet/sing/service"
 "github.com/sagernet/sing/service/filemanager"
)

// An alias keeps this bridge structural and private to the isolated overlay.
// The caller supplies its complete native options, never a mutable root path.
type Dashboard = interface {
 http.FileSystem
 State()(string,string,time.Time,error)
 Fetch(context.Context,*http.Client,string,string)(string,time.Time,error)
 Close()error
}
func OriginalDashboard(ctx context.Context,family string,options any)(Dashboard,error) {
 if !ReadOnly(ctx){return nil,nil}
 owner,ok:=service.FromContext[filemanager.Manager](ctx).(interface{BindOriginalDashboard(string,any)(Dashboard,error)})
 if !ok{return nil,errors.New("protected dashboard original owner unavailable")}
 return owner.BindOriginalDashboard(family,options)
}
