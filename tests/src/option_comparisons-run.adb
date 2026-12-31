separate (Option_Comparisons)
function Run (Base : String; Test : Scenario; Reference : Boolean) return String is
   Start : constant String := D.Current_Directory;
   Side : constant String := (if Reference then "g" else "v");
   Home : constant String := Base & "/home_" & Side;
   Repo : constant String := Base & "/" & Side;
   Worktrees : constant String := "../" & Side & "_wts";
   Submodule : constant String := Base & "/smsub";
   Git : constant String := P.Locate_Command ("git");
   CLI : constant String := Start & "/bin/main";
   Tool : constant String :=
     (if Reference then Git elsif D.Exists (CLI & ".exe") then CLI & ".exe" else CLI);
   Date : Unbounded_String := +"2024-01-02T03:04:05+0100";
   Log, C1, C2, C3 : Unbounded_String;
   N : Natural := 0;
   UTC, Edit_Todo : Boolean := False;

   function Execute
     (Program : String; Args : Words; Vars : Words := []; Input : String := ""; Merge : Boolean := True)
      return Result
   is
      Values : Hostkit.String_Vectors.Vector :=
        [+"LC_ALL=C", +"LANG=C", +"LANGUAGE=C", +"GIT_CONFIG_NOSYSTEM=1", +"TERM=xterm", +"EDITOR=true",
         +("HOME=" & Home), +("GIT_CONFIG_GLOBAL=" & Home & "/.gitconfig"),
         +("GIT_AUTHOR_DATE=" & To_String (Date)), +("GIT_COMMITTER_DATE=" & To_String (Date))];
      Status : Hostkit.Process.Process_Outcome;
      Stdout : constant String := Base & "/stdout";
   begin
      if UTC then
         Values.Append (+"TZ=UTC");
      end if;
      if Edit_Todo then
         Values.Append (+("GIT_SEQUENCE_EDITOR=" & Repo & "/.git/todo-editor"));
      end if;
      for V of Vars loop
         Values.Append (V);
      end loop;
      Values.Append (+Program);
      for Arg of Args loop
         Values.Append (Arg);
      end loop;
      F.Write_Raw_File (Base & "/stdin", Input);
      Status := Environment_Runs.Run
        (Values, Stdin_Path => Base & "/stdin", Stdout_Path => Stdout,
         Stderr_Path => (if Merge then Stdout else Base & "/stderr"), Timeout_Ms => 15_000);
      if not Status.Started or else Status.Timed_Out then
         raise Program_Error with "could not complete " & Program;
      end if;
      return (Status.Exit_Status, +F.Read_Raw_File (Stdout));
   end Execute;

   procedure Prepare (Args : Words; Vars : Words := []) is
      --  Setup includes deliberate merge conflicts and missing refs.
      Item : constant Result := Execute (Git, Args, Vars);
   begin
      if Item.Status in 126 | 127 then
         raise Program_Error with To_String (Item.Output);
      end if;
   end Prepare;

   function Git_Text (Args : Words) return String is
     (To_String (Execute (Git, Args, Merge => False).Output));

   function Revision (Ref : String) return String is
      Value : constant String := Git_Text ([+"rev-parse", +Ref]);
   begin
      return (if Value'Length > 0 and then Value (Value'Last) = LF then Value (1 .. Value'Last - 1) else Value);
   end Revision;

   function Stash_Id (Program : String) return String is
      Value : constant String := To_String (Execute (Program, [+"stash", +"create"], Merge => False).Output);
   begin
      return (if Value'Length > 0 and then Value (Value'Last) = LF then Value (1 .. Value'Last - 1) else Value);
   end Stash_Id;

   procedure Put (Path, Value : String; More : Boolean := False) is
   begin
      --  Windows makes no new content in a hidden file, as git's own .git
      --  file of a worktree is there.
      if not More and then Hostkit.Fs.Uses_Dos_Filename_Rules (".")
        and then D.Exists (Path) and then not Hostkit.Fs.Delete_File (Path)
      then
         raise Program_Error with "cannot replace " & Path;
      end if;
      if More and then D.Exists (Path) then
         F.Write_Raw_File (Path, F.Read_Raw_File (Path) & Value);
      else
         F.Write_Raw_File (Path, Value);
      end if;
   end Put;

   procedure Remove (Path : String) is
      use type D.File_Kind;
   begin
      if D.Exists (Path) then
         if D.Kind (Path) = D.Directory then
            Version.Test_Support.Cleanup (Path);
         else
            D.Delete_File (Path);
         end if;
      end if;
   end Remove;

   procedure Replace_Text (Path, Old, Value : String) is
   begin
      Put (Path, Changed (F.Read_Raw_File (Path), Old, Value));
   end Replace_Text;

   procedure Copy_Into_Log (Path : String) is
   begin
      if D.Exists (Path) then
         Append (Log, F.Read_Raw_File (Path));
      end if;
   end Copy_Into_Log;

   procedure State is
   begin
      Copy_Into_Log (".git/HEAD");
      Append (Log, Git_Text ([+"log", +"--all", +"--format=%h|%an|%ae|%ad|%cn|%P|%s|%b"]));
      Append (Log, Execute (Git, [+"status", +"--porcelain=v1", +"-b"]).Output);
      Append (Log, Git_Text ([+"reflog", +"-2", +"--format=%gs"]));
      declare
         Branches : constant String := Git_Text ([+"branch", +"-vv", +"--no-color"]);
         First : Positive := Branches'First;
      begin
         for I in Branches'Range loop
            if Branches (I) = LF then
               Append (Log, Ada.Strings.Fixed.Trim (Branches (First .. I - 1), Ada.Strings.Right) & LF);
               First := I + 1;
            end if;
         end loop;
      end;
   end State;

   procedure Save (Item : Result) is
   begin
      Append (Log, Item.Output);
      Append (Log, "[rc=" & Image (Item.Status) & "]" & LF);
   end Save;

   procedure Check
     (Label : String; Args : Words; Program : String := Tool; Vars : Words := [];
      Input : String := ""; Save_State : Boolean := True; Dump : Boolean := False)
   is
      Item : constant Result := Execute (Program, Args, Vars, Input, Merge => not Dump);
   begin
      Append (Log, "$ " & Label & LF);
      if Dump then
         Copy_Into_Log (Base & "/stderr");
         Save (Execute ("od", [1 => +"-c"], Input => To_String (Item.Output)));
      else
         Save (Item);
      end if;
      if Save_State and then Test < Notes_Options then
         State;
      end if;
   end Check;

   procedure File_Change (Label : String) is
   begin
      Append (Log, "$ " & Label & LF & "[rc=0]" & LF);
   end File_Change;

   procedure Log_Input (Data : String; Args : Words) is
   begin
      Save (Execute (Git, Args, Input => Data));
   end Log_Input;

   procedure Dump_Blanks is
   begin
      Append (Log, "$ blanks bytes" & LF);
      Append (Log, Execute ("od", [+"-c", +"blanks.txt"]).Output);
   end Dump_Blanks;

   function Counts_Empty_Lines return Boolean is
     (Git_Text ([+"grep", +"-c", +"^$", +"pend.txt"]) = "pend.txt:1" & LF);

   procedure Seed is
   begin
      Prepare ([+"init", +"-q"]);
      Prepare ([+"config", +"user.email", +"a@b"]);
      Prepare ([+"config", +"user.name", +"A"]);
      Put ("f", "one" & LF & "two" & LF);
      Put ("keep", "k" & LF);
      Prepare ([+"add", +"f", +"keep"]);
      Prepare ([+"commit", +"-qm", +"first"],
               [+"GIT_AUTHOR_NAME=Orig", +"GIT_AUTHOR_EMAIL=o@o", +"GIT_AUTHOR_DATE=2001-01-01T00:00:00+0000"]);
   end Seed;

   procedure Setup_Submodule is
      Old : constant String := D.Current_Directory;
   begin
      if not D.Exists (Submodule) then
         Prepare ([+"init", +"-q", +Submodule]);
         D.Set_Directory (Submodule);
         Prepare ([+"config", +"user.email", +"a@b"]);
         Prepare ([+"config", +"user.name", +"A"]);
         for I in 1 .. 3 loop
            Put ("f", Image (I) & LF);
            Prepare ([+"add", +"f"]);
            Prepare ([+"commit", +"-qm", +(if I = 3 then "s3 subject" else "s" & Image (I))]);
         end loop;
         D.Set_Directory (Old);
      end if;
   end Setup_Submodule;

   procedure Advance (Step : Positive) is
   begin
      N := N + 1;
      Date := +("@" & Image (1_000_000_000 + N * Step) & " +0000");
   end Advance;

   procedure Graph_Commit is
      Branch : constant String := Git_Text ([+"branch", +"--show-current"]);
      Path : constant String := "f_" & Branch (1 .. Branch'Last - 1);
   begin
      Advance (1_000);
      Put (Path, Image (N) & LF, More => True);
      Prepare ([+"add", +Path]);
      Prepare ([+"commit", +"-qm", +("c" & Image (N))]);
   end Graph_Commit;

   procedure Graph_Merge (Branch : String) is
   begin
      Advance (1_000);
      Prepare ([+"merge", +"-q", +"--no-ff", +Branch, +"-m", +("m" & Image (N))]);
   end Graph_Merge;

   procedure Graph_Tag (Name : String) is
   begin
      Prepare ([+"tag", +"-a", +Name, +"-m", +Name],
               [1 => +("GIT_COMMITTER_DATE=@" & Image (1_000_000_005 + N * 1_000) & " +0000")]);
   end Graph_Tag;

   procedure Author_Commit (Branch, Author, Email, Message : String; Vars : Words := []) is
   begin
      Advance (86_400);
      Put ("f_" & Branch, Image (N) & LF, More => True);
      Prepare ([+"add", +("f_" & Branch)]);
      Prepare ([+"-c", +("user.name=" & Author), +"-c", +("user.email=" & Email),
                +"commit", +"-q", +"-m", +Message], Vars);
   end Author_Commit;

   --  Match both tools after removing checkout-specific path prefixes.
   function Normalized return String is
      Text : constant String := Changed
        (Changed (Changed (To_String (Log), Base & "/wt_" & Side, "WT"), Repo, "REPO"), [ASCII.CR], "<CR>");
      Data : Unbounded_String;
      First : Positive := Text'First;
      Usage : Boolean := False;
   begin
      if Test not in Worktree_Options | Repair_Options then
         return Text;
      end if;
      for I in Text'Range loop
         if Text (I) = LF then
            declare
               Line : constant String := Text (First .. I - 1);
               function Starts (Prefix : String) return Boolean is
                 (Ada.Strings.Fixed.Index (Line, Prefix) = First);
            begin
               if Starts ("usage: ") then
                  Usage := True;
               elsif Starts ("[rc=") then
                  Usage := False;
               end if;
               if not Usage and then not Starts ("error: expected: ") then
                  Append (Data, Line & LF);
               end if;
               First := I + 1;
            end;
         end if;
      end loop;
      return Changed (Changed (To_String (Data), Side & "_wts", "WTS"), Side & "_up", "UP");
   end Normalized;

   procedure Check_Commit is separate;
   procedure Check_Checkout is separate;
   procedure Check_Add is separate;
   procedure Check_Rebase is separate;
   procedure Check_Diff is separate;
   procedure Check_Log is separate;
   procedure Check_Show is separate;
   procedure Check_Blame is separate;
   procedure Check_Describe is separate;
   procedure Check_Shortlog is separate;
   procedure Check_Grep is separate;
   procedure Check_Notes is separate;
   procedure Check_Tag is separate;
   procedure Check_Branch is separate;
   procedure Check_Stash is separate;
   procedure Check_Worktree is separate;
   procedure Check_Repair is separate;
begin
   D.Create_Path (Repo);
   D.Create_Path (Home);
   D.Set_Directory (Repo);
   Prepare ([+"config", +"--global", +"init.defaultBranch", +"main"]);
   Prepare ([+"config", +"--global", +"advice.detachedHead", +"false"]);
   case Test is
      when Commit_Options => Check_Commit;
      when Checkout_Options => Check_Checkout;
      when Add_Options => Check_Add;
      when Rebase_Options => Check_Rebase;
      when Diff_Options => Check_Diff;
      when Log_Options => Check_Log;
      when Show_Options => Check_Show;
      when Blame_Options => Check_Blame;
      when Describe_Options => Check_Describe;
      when Shortlog_Options => Check_Shortlog;
      when Grep_Options => Check_Grep;
      when Notes_Options => Check_Notes;
      when Tag_Options => Check_Tag;
      when Branch_Options => Check_Branch;
      when Stash_Options => Check_Stash;
      when Worktree_Options => Check_Worktree;
      when Repair_Options => Check_Repair;
   end case;
   D.Set_Directory (Start);
   return Normalized;
exception
   when others =>
      D.Set_Directory (Start);
      raise;
end Run;
