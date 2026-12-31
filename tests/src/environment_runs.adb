with Ada.Characters.Handling;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Project_Tools.Processes;

package body Environment_Runs is
   package Variables renames Ada.Environment_Variables;

   --  Where the name of a NAME=VALUE ends; 0 where Word is none.
   function Name_End (Word : String) return Natural is
      Equals : constant Natural := Ada.Strings.Fixed.Index (Word, "=");
   begin
      return (if Equals > Word'First
                and then (for all C of Word (Word'First .. Equals - 1) =>
                            Ada.Characters.Handling.Is_Alphanumeric (C) or else C = '_')
              then Equals - 1 else 0);
   end Name_End;

   function Run
     (Words             : Hostkit.String_Vectors.Vector;
      Working_Directory : String := "";
      Stdin_Path        : String;
      Stdout_Path       : String;
      Stderr_Path       : String;
      Timeout_Ms        : Natural)
      return Hostkit.Process.Process_Outcome
   is
      type Kept is record
         Name, Value : Unbounded_String;
         Was_Set     : Boolean := False;
      end record;
      Before    : array (1 .. Natural (Words.Length)) of Kept;
      Set_Count : Natural := 0;
      Program   : Unbounded_String;
      Arguments : Hostkit.String_Vectors.Vector;
      Result    : Hostkit.Process.Process_Outcome;
      Leaves_Out : Boolean := False;

      procedure Keep (Name : String) is
         Was_Set : constant Boolean := Variables.Exists (Name);
      begin
         Set_Count := Set_Count + 1;
         Before (Set_Count) :=
           (To_Unbounded_String (Name),
            To_Unbounded_String (if Was_Set then Variables.Value (Name) else ""), Was_Set);
      end Keep;

      --  Last set, first put back: a name set twice ends as it was.
      procedure Put_Back is
      begin
         for I in reverse 1 .. Set_Count loop
            if Before (I).Was_Set then
               Variables.Set (To_String (Before (I).Name), To_String (Before (I).Value));
            else
               Variables.Clear (To_String (Before (I).Name));
            end if;
         end loop;
      end Put_Back;
   begin
      for Item of Words loop
         declare
            Word : constant String := To_String (Item);
            Last : constant Natural := (if Length (Program) = 0 then Name_End (Word) else 0);
         begin
            if Length (Program) > 0 then
               Arguments.Append (Item);
            elsif Last > 0 then
               Keep (Word (Word'First .. Last));
               Variables.Set (Word (Word'First .. Last), Word (Last + 2 .. Word'Last));
            elsif Leaves_Out then
               Keep (Word);
               Variables.Clear (Word);
               Leaves_Out := False;
            elsif Word = "-u" then
               Leaves_Out := True;
            elsif Word /= "" and then Word /= "env" then
               Program := To_Unbounded_String
                 (if Ada.Strings.Fixed.Index (Word, "/") > 0 or else Ada.Strings.Fixed.Index (Word, "\") > 0
                  then Word else Project_Tools.Processes.Locate_Command (Word));
               exit when Length (Program) = 0;
            end if;
         end;
      end loop;
      if Length (Program) > 0 then
         Result := Hostkit.Process.Run_Captured
           (To_String (Program), Arguments, Working_Directory => Working_Directory, Stdin_Path => Stdin_Path,
            Stdout_Path => Stdout_Path, Stderr_Path => Stderr_Path, Timeout_Ms => Timeout_Ms);
      end if;
      Put_Back;
      return Result;
   exception
      when others =>
         Put_Back;
         raise;
   end Run;

end Environment_Runs;
