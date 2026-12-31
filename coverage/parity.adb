with Ada.Command_Line; use Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with GNAT.OS_Lib;

with Parity_Commands; use Parity_Commands;
with Prepare_Fixture;
with Compare_Case;

procedure Parity is
   package D renames Ada.Directories;
   package OS renames GNAT.OS_Lib;
   package Env renames Ada.Environment_Variables;
   use type D.File_Size;
   Root : constant String := D.Current_Directory;
   Here : constant String := Root & "/tools/parity/";
   Validate : constant Boolean := Argument_Count = 1 and then Argument (1) = "--validate";
   Single : constant Boolean := Argument_Count = 2;
   Filter : constant String := (if Argument_Count = 1 and then not Validate then Argument (1) else "");
   Work : constant String := "/tmp/version-parity-" & Img (OS.Pid_To_Integer (OS.Current_Process_Id));
   Failed, Improved : Text;
   Total, Different, Known, Suites : Natural := 0;
   Own_Work : Boolean := False;

   procedure Read (Path : String; Process : access procedure (Line : String)) is
      File : File_Type;
   begin
      Open (File, In_File, Path);
      while not End_Of_File (File) loop
         declare
            Line : constant String := Get_Line (File);
         begin
            if Line /= "" and then Line (1) /= '#' then
               Process (Line);
            end if;
         end;
      end loop;
      Close (File);
   end Read;

   procedure Suite (Fixture, Cases, Subdir : String; Expected : Natural) is
      Count, Diff : Natural := 0;
      Details : Text;
      Name : constant String := D.Simple_Name (Cases);
      function Side (Id, Program, Line : String) return Integer is
         Path : constant String := Work & "/" & Id;
         Code : Integer;
      begin
         Run ("rm", [U ("-rf"), U ("--"), U (Path)]);
         D.Create_Directory (Path);
         D.Set_Directory (Path);
         Prepare_Fixture (Fixture, Work & "/setup");
         if Subdir /= "" then
            D.Set_Directory (Subdir);
         end if;
         Code := Compare_Case (Program, Line, Path);
         D.Set_Directory (Root);
         return Code;
      end Side;

      procedure Validate_Row (Line : String) is
      begin
         if Compare_Case ("", Line, "", Validate_Only => True) /= 0 then
            raise Program_Error with Line;
         end if;
         Total := Total + 1;
      exception
         when others =>
            Put_Line (Name & " invalid case " & Line);
            raise;
      end Validate_Row;

      procedure Compare (Line : String) is
         G : constant Integer := Side ("g", "git", Line);
         V : constant Integer := Side ("o", Env.Value ("V"), Line);
         GE : constant Boolean := D.Size (Work & "/g.err") > 0;
         VE : constant Boolean := D.Size (Work & "/o.err") > 0;
         Paths : constant Args := [U (Work & "/g.out"), U (Work & "/o.out")];
         Result : constant Integer := Execute ("diff", Paths, Work & "/diff");
         F : File_Type;
      begin
         if Result > 1 then
            raise Program_Error with "diff failed";
         end if;
         Count := Count + 1;
         if G /= V or GE /= VE or Result /= 0 then
            Diff := Diff + 1;
            Append (Details, "  DIFF  " & Line & ASCII.LF);
            if G /= V then
               Append (Details, "        exit: git=" & Img (G) & " ours=" & Img (V) & ASCII.LF);
            end if;
            Open (F, In_File, Work & "/diff");
            for I in 1 .. 6 loop
               exit when End_Of_File (F);
               Append (Details, "        " & Get_Line (F) & ASCII.LF);
            end loop;
            Close (F);
            if GE /= VE then
               Append (Details, "        stderr present: git=" & GE'Image & " ours=" & VE'Image & ASCII.LF);
            end if;
         end if;
      end Compare;
   begin
      if not D.Exists (Cases) then
         Put_Line ("MISSING  " & Fixture & " " & Cases);
         Append (Failed, " " & Name);
         return;
      end if;
      if Validate then
         Read (Cases, Validate_Row'Access);
         Suites := Suites + 1;
         return;
      end if;
      Read (Cases, Compare'Access);
      Suites := Suites + 1;
      Total := Total + Count;
      Different := Different + Diff;
      Known := Known + Expected;
      if Single or Diff > Expected then
         Put (Str (Details));
      end if;
      Put (D.Base_Name (Name) & (if Subdir = "" then "" else " (from " & Subdir & ")") & ": " &
           Img (Count) & " cases, " & Img (Count - Diff) & " match, " & Img (Diff) & " differ");
      if not Single and then Diff > Expected then
         Put ("   REGRESSED (" & Img (Expected) & " known)");
         Append (Failed, " " & Name);
      elsif Diff < Expected then
         Put ("   improved (" & Img (Expected) & " known -- lower it in suites.txt)");
         Append (Improved, " " & Name);
      end if;
      New_Line;
   end Suite;

   procedure Schedule (Line : String) is
      I : Positive := Line'First;
      function Next return String is
         First : Positive;
      begin
         while I <= Line'Last and then Line (I) <= ' ' loop
            I := I + 1;
         end loop;
         First := I;
         while I <= Line'Last and then Line (I) > ' ' loop
            I := I + 1;
         end loop;
         return Line (First .. I - 1);
      end Next;
      Fixture : constant String := Next;
      Cases : constant String := Next;
      Subdir : constant String := Next;
      Expected : constant String := Next;
   begin
      if Cases /= "" and then (Filter = "" or else Ada.Strings.Fixed.Index (Cases, Filter) /= 0) then
         Suite (Fixture, Here & Cases, (if Subdir = "-" then "" else Subdir),
                (if Expected = "" then 0 else Natural'Value (Expected)));
      end if;
   end Schedule;

   procedure Cleanup is
   begin
      D.Set_Directory (Root);
      if Own_Work then
         Run ("rm", [U ("-rf"), U ("--"), U (Work)]);
      end if;
   end Cleanup;
begin
   if Argument_Count > 2 then
      raise Constraint_Error with "parity [filter] | parity fixture cases";
   end if;
   if Validate then
      Read (Here & "suites.txt", Schedule'Access);
      Put_Line ("Validated " & Img (Total) & " cases in " & Img (Suites) & " scheduled suites");
      if Length (Failed) /= 0 or else Total = 0 then
         Set_Exit_Status (Failure);
      end if;
      return;
   end if;
   D.Create_Directory (Work, "mode=700");
   Own_Work := True;
   D.Create_Directory (Work & "/home");
   Env.Set ("HOME", Work & "/home");
   Env.Set ("LC_ALL", "C");
   Env.Set ("GIT_CONFIG_NOSYSTEM", "1");
   Env.Clear ("GIT_AUTHOR_NAME");
   Env.Clear ("GIT_AUTHOR_EMAIL");
   Env.Clear ("GIT_COMMITTER_NAME");
   Env.Clear ("GIT_COMMITTER_EMAIL");
   Env.Set ("GIT_AUTHOR_DATE", Base_Date);
   Env.Set ("GIT_COMMITTER_DATE", Env.Value ("GIT_AUTHOR_DATE"));
   Env.Set ("V", D.Full_Name (Env.Value ("V", Root & "/bin/main")));
   if Single then
      Suite (D.Base_Name (Argument (1)), D.Full_Name (Argument (2)), Env.Value ("SUBDIR", ""), 0);
   else
      Read (Here & "suites.txt", Schedule'Access);
      Put_Line ("TOTAL: " & Img (Suites) & " suites, " & Img (Total) & " cases, " &
                Img (Total - Different) & " match, " & Img (Different) & " differ (" & Img (Known) & " known)");
      if Length (Improved) > 0 then
         Put_Line ("now better than recorded:" & Str (Improved));
      end if;
   end if;
   if Length (Failed) > 0 then
      Put_Line ("REGRESSED:" & Str (Failed));
      Set_Exit_Status (Failure);
   end if;
   Cleanup;
exception
   when others =>
      Cleanup;
      raise;
end Parity;
