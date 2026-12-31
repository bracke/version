with GNAT.OS_Lib;

package body Parity_Commands is
   package OS renames GNAT.OS_Lib;

   function Execute
     (Name : String; Params : Args; Output : String := ""; Merge_Errors : Boolean := True) return Integer is
      use type OS.String_Access;
      Path : OS.String_Access := OS.Locate_Exec_On_Path (Name);
      List : OS.Argument_List (Params'Range);
      Code : Integer;
      OK : Boolean;
   begin
      if Path = null then
         raise Program_Error with "missing " & Name;
      end if;
      for I in List'Range loop
         List (I) := new String'(Str (Params (I)));
      end loop;
      if Output = "" then
         Code := OS.Spawn (Path.all, List);
      else
         OS.Spawn (Path.all, List, Output, OK, Code, Merge_Errors);
         if not OK then
            Code := -1;
         end if;
      end if;
      for Item of List loop
         OS.Free (Item);
      end loop;
      OS.Free (Path);
      if Code < 0 then
         raise Program_Error with "cannot execute " & Name;
      end if;
      return Code;
   end Execute;

   procedure Run (Name : String; Params : Args; Output : String := "") is
   begin
      if Execute (Name, Params, Output) /= 0 then
         raise Program_Error with "failed " & Name & " " & Str (Params (1));
      end if;
   end Run;
end Parity_Commands;
