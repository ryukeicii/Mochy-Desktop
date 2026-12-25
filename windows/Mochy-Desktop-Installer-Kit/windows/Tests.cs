using System;
using System.IO;
using System.Web.Script.Serialization;
using Microsoft.Win32;
class Tests{
    static string Run(Engine e,string path,string locale,bool shortcut,bool startup=false){
        return new JavaScriptSerializer().Serialize(e.Install(path,locale,shortcut,startup));
    }
    static void Expect(bool ok,string name){Console.WriteLine(name+" "+ok);if(!ok)throw new Exception(name);}
    [STAThread] static void Main(){
        var path=Product.Root;
        string app=Path.Combine(path,"Mochy.exe");
        Action<string,int?,bool> noop=(p,i,c)=>{};
        try{
            var e=new Engine();
            e.Progress=(p,i,c)=>{if(p=="copy")e.Cancel=true;};
            Expect(Run(e,path,"es-419",true,true).Contains("cancelled")&&!Directory.Exists(path)&&!Product.HasStartup(app),"cancel");
            Expect(Run(new Engine{Progress=noop,Fail=true},path,"ko",true,true).Contains("installError")&&!Directory.Exists(path)&&Product.Location()==null&&!Product.HasStartup(app),"rollback");
            Expect(Run(new Engine{Progress=noop},path,"xx",true).Contains("failed"),"invalid locale");
            Expect(Run(new Engine{Progress=noop},path,"es-419",true,true).Contains("success")&&File.Exists(Product.Menu)&&File.Exists(Product.Desktop)&&Product.HasStartup(app),"clean");
            using(var k=Registry.CurrentUser.OpenSubKey(Product.Key))Expect(k!=null&&(string)k.GetValue("DisplayVersion")==Build.Version,"version");
            Expect(Run(new Engine{Progress=noop,Fail=true},path,"fr",false,false).Contains("failed")&&File.Exists(Product.Desktop)&&Product.Location()==path&&Product.HasStartup(app),"upgrade rollback");
            Expect(Run(new Engine{Progress=noop},path,"fr",false,false).Contains("success")&&!File.Exists(Product.Desktop)&&!Product.HasStartup(app)&&File.ReadAllText(Path.Combine(path,"Mochy.locale"))=="es","upgrade");
        }finally{
            Registry.CurrentUser.DeleteSubKey(Product.Key,false);
            Registry.CurrentUser.DeleteSubKey(Product.RunKey,false);
            if(Path.GetFileName(path)==Build.TestId&&Build.TestId.StartsWith("MochyQA-")&&Directory.Exists(path))Directory.Delete(path,true);
        }
    }
}
