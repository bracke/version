with Ada.Strings.Unbounded;
with Project_Tools.Files;
with Hostkit.Process;
with Project_Tools.Processes;
with GNAT.OS_Lib;

with Version.Test_Support;

package body Version.Git_Fixtures is

   package P renames Project_Tools.Processes;
   package F renames Project_Tools.Files;

   function Capture
     (Dir, Command : String; Input : String := ""; Merge : Boolean := False;
      Expect_Failure : Boolean := False; Errors : Boolean := False; Status : Integer := -1) return String
   is
      use Ada.Strings.Unbounded;
      Words : P.Argument_Vectors.Vector := P.Split_Arguments (Command);
      Name : constant String := To_String (Words.First_Element);
      Program : constant String := (if GNAT.OS_Lib.Is_Absolute_Path (Name) then Name else P.Locate_Command (Name));
      Args : Hostkit.String_Vectors.Vector;
      Result : Hostkit.Process.Process_Outcome;
      Scratch : constant String := Version.Test_Support.Fresh_Temp_Dir ("fixture");
      Base : constant String := Version.Test_Support.Join (Scratch, "fixture");
   begin
      Words.Delete_First;
      for Word of Words loop
         Args.Append (Word);
      end loop;
      F.Write_Raw_File (Base & ".in", Input);
      Result := Hostkit.Process.Run_Captured
        (Program, Args, Working_Directory => Dir, Stdin_Path => Base & ".in", Stdout_Path => Base & ".out",
         Stderr_Path => (if Merge then Base & ".out" else Base & ".err"), Timeout_Ms => 30_000);
      if not Result.Started or else Result.Timed_Out then
         raise Program_Error with "could not complete " & Command;
      elsif (if Status >= 0 then Result.Exit_Status /= Status else (Result.Exit_Status = 0) = Expect_Failure) then
         raise Program_Error with "unexpected status" & Result.Exit_Status'Image & " for " & Command & ASCII.LF
           & F.Read_Raw_File (Base & (if Merge then ".out" else ".err"));
      end if;
      return Data : constant String := F.Read_Raw_File (Base & (if Errors then ".err" else ".out")) do
         Version.Test_Support.Cleanup (Scratch);
      end return;
   exception
      when others =>
         Version.Test_Support.Cleanup (Scratch);
         raise;
   end Capture;

   procedure Compare (Dir, CLI, Args : String; Input : String := "") is
      Expected : constant String := Capture (Dir, "git " & Args, Input);
      Actual : constant String := Capture (Dir, CLI & " " & Args, Input);
   begin
      if Expected /= Actual then
         raise Program_Error with "output differs for " & Args & ASCII.LF & Expected & ASCII.LF & Actual;
      end if;
   end Compare;

   procedure Run (Dir : String; Command : String; Expect_Failure : Boolean := False; Input : String := "") is
      Output : constant String := Capture (Dir, Command, Input, Expect_Failure => Expect_Failure);
      pragma Unreferenced (Output);
   begin
      null;
   end Run;

   procedure Init_Repo_With_One_Commit
     (Root : String)
   is
   begin
      Run (Root, "git init");
      Run (Root, "git config user.email test@example.com");
      Run (Root, "git config user.name Test");
      Run (Root, "git config gc.auto 0");

      Version.Test_Support.Write_Text_File
        (Version.Test_Support.Join (Root, "a.txt"),
         "hello" & Character'Val (10));

      Run (Root, "git add a.txt");
      Run (Root, "git commit -m initial");
   end Init_Repo_With_One_Commit;

   procedure Init_Repo_With_Similar_Files
   (Root : String)
   is
   begin
      Run (Root, "git init");
      Run (Root, "git config user.email test@example.com");
      Run (Root, "git config user.name Test");
      Run (Root, "git config gc.auto 0");

      Version.Test_Support.Write_Text_File
      (Version.Test_Support.Join (Root, "a.txt"),
         "line 1" & Character'Val (10)
         & "line 2" & Character'Val (10)
         & "line 3" & Character'Val (10)
         & "line 4" & Character'Val (10));

      Version.Test_Support.Write_Text_File
      (Version.Test_Support.Join (Root, "b.txt"),
         "line 1" & Character'Val (10)
         & "line 2 changed" & Character'Val (10)
         & "line 3" & Character'Val (10)
         & "line 4" & Character'Val (10));

      Version.Test_Support.Write_Text_File
      (Version.Test_Support.Join (Root, "c.txt"),
         "line 1" & Character'Val (10)
         & "line 2 changed again" & Character'Val (10)
         & "line 3" & Character'Val (10)
         & "line 4" & Character'Val (10));

      Run (Root, "git add a.txt b.txt c.txt");
      Run (Root, "git commit -m similar-files");
   end Init_Repo_With_Similar_Files;

end Version.Git_Fixtures;