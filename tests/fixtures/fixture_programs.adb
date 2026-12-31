with Ada.Characters.Handling;
with Ada.Streams;
with GNAT.SHA1;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Environment_Variables;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with GNAT.OS_Lib;

package body Fixture_Programs is
   package CLI renames Ada.Command_Line;
   package D renames Ada.Directories;
   package IO renames Ada.Text_IO;
   package OS renames GNAT.OS_Lib;
   package Files renames Ada.Streams.Stream_IO;
   use type Files.Count;
   use type OS.String_Access;

   LF : constant Character := ASCII.LF;

   function Self return String is
      Name : OS.String_Access := OS.Locate_Exec_On_Path (CLI.Command_Name);
   begin
      if Name = null then
         raise IO.Name_Error with CLI.Command_Name;
      end if;
      return Path : constant String := Name.all do
         OS.Free (Name);
      end return;
   end Self;

   --  Tests change the working directory after elaboration.
   Executable : constant String := Self;

   function Tool return String is
      Base : constant String := D.Containing_Directory (Executable) & "/test_fixture";
   begin
      return (if D.Exists (Base & ".exe") then Base & ".exe" else Base);
   end Tool;

   --  Keep each copy self-contained when the test moves a workspace.
   --  Append a fixed action number and inert data after the executable.
   procedure Install (Path : String; Job : Action; Data : String := ""; For_Git : Boolean := True) is
      Source : constant String := Tool;
      Suffix : constant String := ".exe";
      Is_Exe : constant Boolean := Ada.Strings.Fixed.Tail (Source, Suffix'Length) = Suffix;
      Target : constant String :=
        (if For_Git and then Is_Exe and then Ada.Strings.Fixed.Tail (Path, Suffix'Length) /= Suffix
         then Path & Suffix else Path);
      File : Files.File_Type;
   begin
      D.Copy_File (Source, Target);
      Files.Open (File, Files.Append_File, Target);
      String'Write (Files.Stream (File), Data);
      Integer'Write (Files.Stream (File), Data'Length);
      Action'Write (Files.Stream (File), Job);
      String'Write (Files.Stream (File), "VFX1");
      Files.Close (File);
      OS.Set_Executable (Target);
   end Install;

   procedure Write (Path, Value : String) is
      File : Files.File_Type;
   begin
      Files.Create (File, Files.Out_File, Path);
      String'Write (Files.Stream (File), Value);
      Files.Close (File);
   end Write;

   function Read (Path : String) return String is
      File : Files.File_Type;
   begin
      Files.Open (File, Files.In_File, Path);
      return Data : String (1 .. Natural (Files.Size (File))) do
         String'Read (Files.Stream (File), Data);
         Files.Close (File);
      end return;
   end Read;

   procedure Capture_Git (Args : in out OS.Argument_List; Path : String) is
      Git : OS.String_Access := OS.Locate_Exec_On_Path ("git");
      OK : Boolean := False;
      Code : Integer;
   begin
      if Git /= null then
         OS.Spawn (Git.all, Args, Path, OK, Code, Err_To_Out => False);
      end if;
      OS.Free (Git);
      for Arg of Args loop
         OS.Free (Arg);
      end loop;
      if not OK or else Code /= 0 then
         CLI.Set_Exit_Status (CLI.Failure);
      end if;
   end Capture_Git;

   procedure Edit_Todo (Job : Action; Path : String) is
      Text : constant String := Read (Path);
      Next : constant Natural := Ada.Strings.Fixed.Index (Text, [LF]) + 1;
      Start : constant Natural := (if Job = Squash then Next else 1);
   begin
      if Job = Drop_First then
         Write (Path, Text (Next .. Text'Last));
      elsif Start + 3 <= Text'Last and then Text (Start .. Start + 3) = "pick" then
         Write (Path, Text (1 .. Start - 1) & (if Job = Squash then "squash" else "edit")
                & Text (Start + 4 .. Text'Last));
      end if;
   end Edit_Todo;

   procedure Execute (Job : Action; Data : String) is
      package Env renames Ada.Environment_Variables;
      function Arg (N : Positive) return String renames CLI.Argument;
      procedure Print_Args is
      begin
         for I in 1 .. CLI.Argument_Count loop
            if I > 1 then
               IO.Put (' ');
            end if;
            IO.Put (Arg (I));
         end loop;
         IO.New_Line;
      end Print_Args;
   begin
      case Job is
         when Reject =>
            CLI.Set_Exit_Status (CLI.Failure);
         when Mark | Block | Delayed =>
            if Job = Delayed then
               delay 1.0;
            end if;
            declare
               Split : constant Natural := Ada.Strings.Fixed.Index (Data, [LF]);
            begin
               Write (Data (Data'First .. Split - 1), Data (Split + 1 .. Data'Last) & LF);
            end;
            if Job = Block then
               CLI.Set_Exit_Status (CLI.Failure);
            end if;
         when Message =>
            Write (Arg (1), Data & LF);
         when Head =>
            declare
               Id : OS.Argument_List := [new String'("rev-parse"), new String'("HEAD")];
               Subject : OS.Argument_List := [new String'("log"), new String'("--format=%s"), new String'("-1")];
            begin
               Capture_Git (Id, "post-commit-head.txt");
               Capture_Git (Subject, "post-commit-subject.txt");
            end;
         when Worktree =>
            Write ("post-commit-pwd.txt", D.Current_Directory & LF);
            Write ("post-commit-work-tree.txt", Env.Value ("GIT_WORK_TREE") & LF);
         when Output =>
            IO.Put_Line ("stdout-line");
            IO.Put_Line (IO.Standard_Error, "stderr-line");
         when Environment =>
            Write ("hook-pwd.txt", D.Current_Directory & LF);
            Write ("hook-git-dir.txt", Env.Value ("GIT_DIR") & LF);
            Write ("hook-common-dir.txt", Env.Value ("GIT_COMMON_DIR") & LF);
            Write ("hook-work-tree.txt", Env.Value ("GIT_WORK_TREE") & LF);
            Write ("hook-index-file.txt", Env.Value ("GIT_INDEX_FILE") & LF);
         when Checkout =>
            Write (Data, Arg (1) & " " & Arg (2) & " " & Arg (3) & LF);
         when Push =>
            Write ("pre-push-args.txt", Arg (1) & LF & Arg (2) & LF);
         when Merge =>
            declare
               package Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
               Lines : Sets.Set;
               File : IO.File_Type;
               procedure Collect (Name, Value : String) is
               begin
                  if Ada.Strings.Fixed.Index (Name, "GIT_") = 1 then
                     Lines.Include (Name & "=" & Value);
                  end if;
               end Collect;
            begin
               Env.Iterate (Collect'Access);
               IO.Create (File, IO.Out_File, Data);
               for Line of Lines loop
                  IO.Put_Line (File, Line);
               end loop;
               IO.Close (File);
            end;
         when Submodule_Path =>
            IO.Put_Line ("P=" & Env.Value ("sm_path"));
         when Submodule_Environment =>
            IO.Put_Line (Env.Value ("name") & "|" & Env.Value ("sm_path") & "|" & Env.Value ("displaypath")
                         & "|" & Env.Value ("sha1") & "|" & Env.Value ("toplevel"));
         when Config_Hook =>
            IO.Put_Line (Data);
         when Diff_Values =>
            declare
               function Value (N : Positive) return String is
                  Text : constant String := Read (Arg (N));
               begin
                  return Ada.Strings.Fixed.Trim (Text, Ada.Strings.Maps.To_Set (LF), Ada.Strings.Maps.To_Set (LF));
               end Value;
            begin
               IO.Put_Line ("LOCAL=" & Value (1) & " REMOTE=" & Value (2));
            end;
         when Diff_Tool =>
            IO.Put_Line ("TOOL " & D.Simple_Name (Arg (1)) & " " & D.Simple_Name (Arg (2)));
            for I in 1 .. 2 loop
               IO.Put_Line (if I = 1 then "--L--" else "--R--");
               if D.Exists (Arg (I)) and then Arg (I) /= "/dev/null" then
                  IO.Put (Read (Arg (I)));
               end if;
            end loop;
         when Print_Hook =>
            IO.Put ("hook ran: ");
            Print_Args;
         when Probe =>
            if D.Exists ("flag.txt") and then Ada.Strings.Fixed.Index (Read ("flag.txt"), "bug") > 0 then
               CLI.Set_Exit_Status (CLI.Failure);
            end if;
         when Keep =>
            null;
         when Squash | Edit_First | Drop_First =>
            Edit_Todo (Job, Arg (1));
         when File_Hook =>
            IO.Put_Line ("FILE-HOOK");
         when Error_Hook =>
            IO.Put ("hook out ");
            Print_Args;
            IO.Flush;
            IO.Put_Line (IO.Standard_Error, "err");
            CLI.Set_Exit_Status (3);
         when Credential =>
            if Arg (1) = "get" then
               IO.Put_Line ("username=alice");
               IO.Put_Line ("password=s3cret");
            elsif Arg (1) in "store" | "erase" then
               declare
                  File : IO.File_Type;
               begin
                  if D.Exists ("log") then
                     IO.Open (File, IO.Append_File, "log");
                  else
                     IO.Create (File, IO.Out_File, "log");
                  end if;
                  IO.Put_Line (File, (if Arg (1) = "store" then "STORE" else "ERASE"));
                  IO.Close (File);
               end;
            end if;
         when Notes_Editor | Tag_Editor | Description_Editor =>
            Write (D.Containing_Directory (Arg (1)) & "/../captured.txt", Read (Arg (1)));
            case Job is
               when Notes_Editor => Write (Arg (1), "edited note" & LF & "# a comment line" & LF & LF & LF);
               when Tag_Editor => Write (Arg (1), "edited tag msg" & LF & "# a comment" & LF & LF
                                         & "body" & LF & LF & LF);
               when others => Write (Arg (1), "my description" & LF & "# comment" & LF);
            end case;
         when Template_Editor =>
            Write ("tmpl.txt", Read (Arg (1)));
            Write (Arg (1), "ed" & Read (Arg (1)));
         when Uppercase =>
            IO.Put (Ada.Characters.Handling.To_Upper (Read (Arg (1))));
         when Change_Message =>
            while not IO.End_Of_File loop
               declare
                  Line : constant String := IO.Get_Line;
                  Target : constant String := (if Data = "" then "base" else Data);
                  Pos : constant Natural := Ada.Strings.Fixed.Index (Line, Target);
               begin
                  if Pos = 0 then
                     IO.Put_Line (Line);
                  else
                     IO.Put_Line (Line (Line'First .. Pos - 1) & Ada.Characters.Handling.To_Upper (Target)
                                  & Line (Pos + Target'Length .. Line'Last));
                  end if;
               end;
            end loop;
         when Merge_Driver =>
            Write (Arg (2), Read (Arg (1)));
            CLI.Set_Exit_Status (CLI.Failure);
         when Bisect =>
            declare
               Text : constant String := Read ("f");
            begin
               for C in Character range '1' .. '4' loop
                  if Ada.Strings.Fixed.Index (Text, "v" & C & LF) > 0 then
                     return;
                  end if;
               end loop;
               CLI.Set_Exit_Status (CLI.Failure);
            end;
      end case;
   end Execute;

   --  Break one fanout entry while retaining the Git file checksum.
   procedure Corrupt_Index is
      Path : constant String := ".git/objects/pack/multi-pack-index";
      Bytes : String := Read (Path);
      Offset : Natural := 0;
      Pos : Positive := 13;
   begin
      for I in 1 .. Character'Pos (Bytes (7)) loop
         if Bytes (Pos .. Pos + 3) = "OIDF" then
            for J in Pos + 4 .. Pos + 11 loop
               Offset := Offset * 256 + Character'Pos (Bytes (J));
            end loop;
            Bytes (Offset + 513 .. Offset + 516) := ASCII.NUL & ASCII.NUL & ASCII.ETX & Character'Val (232);
            declare
               Hash : constant Ada.Streams.Stream_Element_Array :=
                 GNAT.SHA1.Digest (Bytes (1 .. Bytes'Last - 20));
               At_Byte : Positive := Bytes'Last - 19;
            begin
               for B of Hash loop
                  Bytes (At_Byte) := Character'Val (B);
                  At_Byte := At_Byte + 1;
               end loop;
            end;
            Write (Path, Bytes);
            return;
         end if;
         Pos := Pos + 12;
      end loop;
      raise IO.Data_Error with "missing fanout chunk";
   end Corrupt_Index;

   procedure Run is
      File : Files.File_Type;
      Magic : String (1 .. 4);
      Job : Action;
      Length : Natural;
      Footer : constant Files.Count := Integer'Stream_Size / 8 + Action'Stream_Size / 8 + 4;
   begin
      if D.Simple_Name (Executable) in "test_fixture" | "test_fixture.exe" and then CLI.Argument_Count = 1 then
         declare
            Mode : constant String := CLI.Argument (1);
         begin
            if Mode = "corrupt-index" then
               Corrupt_Index;
            else
               raise IO.Data_Error with "unknown fixture";
            end if;
            return;
         end;
      end if;
      Files.Open (File, Files.In_File, Executable);
      Files.Set_Index (File, Files.Size (File) - Footer + 1);
      Integer'Read (Files.Stream (File), Length);
      Action'Read (Files.Stream (File), Job);
      String'Read (Files.Stream (File), Magic);
      if Magic /= "VFX1" or else Length > 65_536 or else not Job'Valid then
         raise IO.Data_Error with "missing test fixture configuration";
      end if;
      declare
         Data : String (1 .. Length);
      begin
         Files.Set_Index (File, Files.Size (File) - Footer - Files.Count (Length) + 1);
         String'Read (Files.Stream (File), Data);
         Files.Close (File);
         Execute (Job, Data);
      end;
   end Run;
end Fixture_Programs;
