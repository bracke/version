with Integration_Scenarios;
with Project_Tools.Files;
with Native_Comparisons;
with Option_Comparisons;
with Fixture_Programs;
with Ada.Directories;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with AUnit.Assertions;     use AUnit.Assertions;
with AUnit.Test_Cases;     use AUnit.Test_Cases;

with Version.Test_Support;
with Version.Git_Fixtures;
with Version.Init;
with Version.Write;
with Version.Refs;
with Version.Repository;
with Version.Cherry_Pick_State;
with Version.Revert_State;
with Version.Platform;

package body CLI_Integration_Tests is

   LF : constant Character := Character'Val (10);

   procedure Configure_User (Root : String) is
   begin
      Version.Git_Fixtures.Run (Root, "git config user.email test@example.com");
      Version.Git_Fixtures.Run (Root, "git config user.name Test");
      Version.Git_Fixtures.Run (Root, "git config gc.auto 0");
   end Configure_User;

   procedure Write_File (Root, Name, Content : String) is
   begin
      Version.Test_Support.Write_Text_File
        (Version.Test_Support.Join (Root, Name), Content);
   end Write_File;

   function File_Text (Root, Name : String) return String is
   begin
      return Version.Test_Support.Read_Text_File
        (Version.Test_Support.Join (Root, Name));
   end File_Text;

   package Commands renames Version.Git_Fixtures;
   Sides : constant String := "gv";

   procedure Seed_Pair (Root : String; Feature : Boolean := False) is
      Dates : constant String := "env GIT_AUTHOR_DATE='1700000000 +0000' GIT_COMMITTER_DATE='1700000000 +0000' ";
   begin
      for Side of Sides loop
         declare
            Path : constant String := Root & "/" & Side;
         begin
            Commands.Run (Root, "git init -q " & Side);
            Configure_User (Path);
            Write_File (Path, "f", (if Feature then "a" else "x") & LF);
            Commands.Run (Path, "git add f");
            Commands.Run (Path, Dates & "git commit -qm c1");
            if Feature then
               Write_File (Path, "f", "a" & LF & "b" & LF);
               Commands.Run (Path, "git add f");
               Commands.Run (Path, Dates & "git commit -qm c2");
               Commands.Run (Path, "git branch feature HEAD~1");
            end if;
         end;
      end loop;
      Assert (Commands.Capture (Root, "git -C g rev-parse HEAD")
              = Commands.Capture (Root, "git -C v rev-parse HEAD"), "initial commits");
   end Seed_Pair;

   procedure Check_Notes (Root, CLI, Args, Expected : String; Code : Integer) is
      Reference : constant String :=
        Commands.Capture (Root & "/g", "git " & Args, Errors => True, Status => Code);
      Actual : constant String :=
        Commands.Capture (Root & "/v", CLI & " " & Args, Errors => True, Status => Code);
   begin
      Assert (Reference = Actual, "notes diagnostics");
      for Side of Sides loop
         Assert (Commands.Capture (Root & "/" & Side, "git notes show") = Expected & LF, "stored note");
      end loop;
   end Check_Notes;

   procedure Check_Import (Root, Left, Right : String; Compare_Commit : Boolean := False) is
      procedure Check (Action : String) is
         Args : constant String := " " & Action & " refs/heads/master";
      begin
         Assert (Commands.Capture (Root, "git -C " & Left & Args)
                 = Commands.Capture (Root, "git -C " & Right & Args), "fast-import " & Action);
      end Check;
   begin
      Check ("ls-tree");
      Check ("rev-parse");
      if Compare_Commit then
         Check ("cat-file -p");
      end if;
   end Check_Import;

   procedure Cherry_Pick_CLI_Merge_Mainline_Options
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "base.txt", "base" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add base.txt");
      Version.Write.Save ("base");
      Version.Git_Fixtures.Run (Root, "git checkout -b side");
      Write_File (Root, "side.txt", "side" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add side.txt");
      Version.Git_Fixtures.Run (Root, "git commit -m side");
      declare
         Side_Parent : constant String :=
           Version.Refs.Current_Commit_Id (Version.Repository.Open);
      begin
         Version.Git_Fixtures.Run (Root, "git checkout main");
         Write_File (Root, "main.txt", "main" & Character'Val (10));
         Version.Git_Fixtures.Run (Root, "git add main.txt");
         Version.Git_Fixtures.Run (Root, "git commit -m main");
         declare
            Main_Parent : constant String :=
              Version.Refs.Current_Commit_Id (Version.Repository.Open);
         begin
            Version.Git_Fixtures.Run (Root, "git merge --no-ff side -m merge-side");
            declare
               Merge_Commit : constant String :=
                 Version.Refs.Current_Commit_Id (Version.Repository.Open);
            begin
               Version.Git_Fixtures.Run (Root, "git reset --hard " & Main_Parent);
               Version.Git_Fixtures.Run (Root, CLI & " cherry-pick -m 1 " & Merge_Commit);
               Assert (File_Text (Root, "side.txt") = "side",
                       "CLI -m 1 cherry-pick must replay side changes");
               Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");

               Version.Git_Fixtures.Run (Root, "git reset --hard " & Side_Parent);
               Version.Git_Fixtures.Run (Root, CLI & " cherry-pick --mainline 2 " & Merge_Commit);
               Assert (File_Text (Root, "main.txt") = "main",
                       "CLI --mainline 2 cherry-pick must replay main changes");
               Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");
            end;
         end;
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Cherry_Pick_CLI_Merge_Mainline_Options;

   procedure Cherry_Pick_CLI_Invalid_Mainline_No_Mutation
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "base.txt", "base" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add base.txt");
      Version.Write.Save ("base");
      Version.Git_Fixtures.Run (Root, "git checkout -b side");
      Write_File (Root, "side.txt", "side" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add side.txt");
      Version.Git_Fixtures.Run (Root, "git commit -m side");
      declare
         Side_Parent : constant String :=
           Version.Refs.Current_Commit_Id (Version.Repository.Open);
      begin
         Version.Git_Fixtures.Run (Root, "git checkout main");
         Write_File (Root, "main.txt", "main" & Character'Val (10));
         Version.Git_Fixtures.Run (Root, "git add main.txt");
         Version.Git_Fixtures.Run (Root, "git commit -m main");
         declare
            Original_Head : constant String :=
              Version.Refs.Current_Commit_Id (Version.Repository.Open);
         begin
            Version.Git_Fixtures.Run (Root, "git merge --no-ff side -m merge-side");
            declare
               Merge_Commit : constant String :=
                 Version.Refs.Current_Commit_Id (Version.Repository.Open);
            begin
               Version.Git_Fixtures.Run (Root, "git reset --hard " & Original_Head);
               Version.Git_Fixtures.Run (Root, CLI & " cherry-pick -m 0 " & Merge_Commit, Expect_Failure => True);
               Assert (Version.Refs.Current_Commit_Id (Version.Repository.Open) = Original_Head,
                       "CLI invalid mainline must not move HEAD");
               Assert (not Version.Cherry_Pick_State.State_Exists (Version.Repository.Open),
                       "CLI invalid mainline must not write cherry-pick state");
               Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");

               Version.Git_Fixtures.Run (Root, CLI & " cherry-pick -m 1 " & Side_Parent, Expect_Failure => True);
               Assert (Version.Refs.Current_Commit_Id (Version.Repository.Open) = Original_Head,
                       "CLI mainline on non-merge must not move HEAD");
               Assert (not Version.Cherry_Pick_State.State_Exists (Version.Repository.Open),
                       "CLI mainline on non-merge must not write state");
               Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");
            end;
         end;
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Cherry_Pick_CLI_Invalid_Mainline_No_Mutation;

   procedure Revert_CLI_Merge_Mainline_Options
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "base.txt", "base" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add base.txt");
      Version.Write.Save ("base");
      Version.Git_Fixtures.Run (Root, "git checkout -b side");
      Write_File (Root, "side.txt", "side" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add side.txt");
      Version.Git_Fixtures.Run (Root, "git commit -m side");
      Version.Git_Fixtures.Run (Root, "git checkout main");
      Write_File (Root, "main.txt", "main" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add main.txt");
      Version.Git_Fixtures.Run (Root, "git commit -m main");
      Version.Git_Fixtures.Run (Root, "git merge --no-ff side -m merge-side");
      declare
         Merge_Commit : constant String :=
           Version.Refs.Current_Commit_Id (Version.Repository.Open);
      begin
         Version.Git_Fixtures.Run (Root, CLI & " revert -m 1 " & Merge_Commit);
         Assert (not Ada.Directories.Exists
                   (Version.Test_Support.Join (Root, "side.txt")),
                 "CLI -m 1 revert must remove side changes");
         Assert (File_Text (Root, "main.txt") = "main",
                 "CLI -m 1 revert must keep mainline content");
         Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");

         Version.Git_Fixtures.Run (Root, "git reset --hard " & Merge_Commit);
         Version.Git_Fixtures.Run (Root, CLI & " revert --mainline 2 " & Merge_Commit);
         Assert (not Ada.Directories.Exists
                   (Version.Test_Support.Join (Root, "main.txt")),
                 "CLI --mainline 2 revert must remove main changes");
         Assert (File_Text (Root, "side.txt") = "side",
                 "CLI --mainline 2 revert must keep side mainline content");
         Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Revert_CLI_Merge_Mainline_Options;

   procedure Revert_CLI_Invalid_Mainline_No_Mutation
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "base.txt", "base" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add base.txt");
      Version.Write.Save ("base");
      Write_File (Root, "change.txt", "change" & Character'Val (10));
      Version.Git_Fixtures.Run (Root, "git add change.txt");
      Version.Write.Save ("change");
      declare
         Non_Merge : constant String :=
           Version.Refs.Current_Commit_Id (Version.Repository.Open);
         Original_Head : constant String := Non_Merge;
      begin
         Version.Git_Fixtures.Run (Root, CLI & " revert -m", Expect_Failure => True);
         Assert (Version.Refs.Current_Commit_Id (Version.Repository.Open) = Original_Head,
                 "CLI missing mainline parent must not move HEAD");
         Assert (not Version.Revert_State.State_Exists (Version.Repository.Open),
                 "CLI missing mainline parent must not write revert state");
         Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");

         Version.Git_Fixtures.Run (Root, CLI & " revert -m 1 " & Non_Merge, Expect_Failure => True);
         Assert (Version.Refs.Current_Commit_Id (Version.Repository.Open) = Original_Head,
                 "CLI mainline on non-merge revert must not move HEAD");
         Assert (not Version.Revert_State.State_Exists (Version.Repository.Open),
                 "CLI mainline on non-merge revert must not write state");
         Assert (Version.Git_Fixtures.Capture (Root, "git status --porcelain") = "", "dirty worktree");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Revert_CLI_Invalid_Mainline_No_Mutation;

   procedure Pull_Fast_Forward_And_Up_To_Date
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI     : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      Remote  : constant String := Root;
      Work    : constant String := Root & "-work";
   begin
      --  Build the remote with one commit.
      Version.Init.Init (Remote);
      Configure_User (Remote);
      Ada.Directories.Set_Directory (Remote);
      Write_File (Remote, "f.txt", "a" & LF);
      Version.Git_Fixtures.Run (Remote, "git add f.txt");
      Version.Write.Save ("c1");

      --  Clone it (configures origin and upstream tracking).
      Version.Git_Fixtures.Run
        (Old_Dir,
         "git clone --quiet """ & Remote & """ """ & Work & """");
      Configure_User (Work);

      --  Advance the remote.
      Ada.Directories.Set_Directory (Remote);
      Write_File (Remote, "f.txt", "a" & LF & "b" & LF);
      Version.Git_Fixtures.Run (Remote, "git add f.txt");
      Version.Write.Save ("c2");

      --  Pull into the clone: fast-forward to the remote state.
      Version.Git_Fixtures.Run (Work, CLI & " pull");
      Assert
        (File_Text (Work, "f.txt") = "a" & LF & "b",
         "pull must fast-forward the working file to the remote state");

      --  Pulling again must still succeed (already up to date).
      Version.Git_Fixtures.Run (Work, CLI & " pull");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Pull_Fast_Forward_And_Up_To_Date;

   procedure Pull_Without_Upstream_Fails
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI     : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      Raised  : Boolean := False;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f.txt", "a" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Write.Save ("c1");

      begin
         Version.Git_Fixtures.Run (Root, CLI & " pull");
      exception
         when others =>
            Raised := True;
      end;

      Ada.Directories.Set_Directory (Old_Dir);
      Assert (Raised, "pull without tracking information must fail");
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Pull_Without_Upstream_Fails;

   --  Regression: `version shortlog` must match `git shortlog` byte-for-byte
   --  across default, -s, -n, and bundled -sn -- exercising within-group
   --  subject order (oldest first) and the -n count-then-name tie-break.
   procedure Shortlog_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);

      procedure Commit (Name, Subject : String) is
      begin
         Commands.Run
           (Root, "env GIT_AUTHOR_NAME='" & Name & "' GIT_AUTHOR_EMAIL='" & Name & "@x'"
            & " GIT_COMMITTER_NAME='" & Name & "' GIT_COMMITTER_EMAIL='" & Name & "@x'"
            & " git commit -q --allow-empty -m '" & Subject & "'");
      end Commit;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      --  Alice x2, Bob x2 (count tie), Carol x1 -> exercises the tie-break.
      Commit ("Alice", "add feature");
      Commit ("Bob", "fix bug");
      Commit ("Alice", "another thing");
      Commit ("Carol", "z last");
      Commit ("Bob", "second bob");

      declare
         procedure Check (Opt : String) is
         begin
            Version.Git_Fixtures.Compare (Root, CLI, "shortlog " & Opt & " HEAD");
         end Check;
      begin
         Check ("");
         Check ("-s");
         Check ("-n");
         Check ("-sn");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Shortlog_Matches_Git;

   --  Regression: `log` must be a full reachability walk over ALL parents in
   --  commit-date order, not a first-parent-only follow (which silently
   --  dropped every commit reachable only through a merge's later parent).
   --  Also covers the "Merge: <p1> <p2>" header and git's rule that merge
   --  commits emit no diff under --stat/-p by default.
   procedure Log_Merge_History_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      D : constant String :=
        "GIT_AUTHOR_DATE='1700000000 +0000'"
        & " GIT_COMMITTER_DATE='1700000000 +0000' ";
      procedure Oracle (Cmd : String) is
      begin
         Version.Git_Fixtures.Compare (Root, CLI, Cmd);
      end Oracle;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "a", "1" & LF);
      Version.Git_Fixtures.Run (Root, "git add a");
      Version.Git_Fixtures.Run (Root, "env " & D & "git commit -q -m c1");
      Write_File (Root, "a", "2" & LF);
      Version.Git_Fixtures.Run (Root, "env " & D & "git commit -qam c2");
      --  Branch off c1 and add a commit reachable ONLY via the merge's
      --  second parent.
      Version.Git_Fixtures.Run (Root, "git checkout -q -B topic HEAD~1");
      Write_File (Root, "btopic", "t" & LF);
      Version.Git_Fixtures.Run (Root, "git add btopic");
      Version.Git_Fixtures.Run (Root, "env " & D & "git commit -q -m t1_on_topic");
      Version.Git_Fixtures.Run (Root, "git checkout -q main");
      Version.Git_Fixtures.Run (Root, "env " & D & "git merge -q --no-ff topic -m M_merge");
      Write_File (Root, "a", "3" & LF);
      Version.Git_Fixtures.Run (Root, "env " & D & "git commit -qam after_merge");

      Oracle ("log --oneline");
      Oracle ("log");
      Oracle ("log --stat");
      Oracle ("log -p");
      Oracle ("log --format='%H|%P|%s'");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Log_Merge_History_Matches_Git;

   --  Regression: `apply --index` must honour git's precondition that the
   --  working-tree file already matches the index -- on a dirty worktree git
   --  refuses (exit 1) and changes nothing; version used to apply and stage
   --  anyway, silently clobbering the worktree/index. --cached is exempt.
   procedure Apply_Index_Precondition_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f", "a" & LF & "b" & LF & "c" & LF);
      Version.Git_Fixtures.Run (Root, "git add f");
      Version.Git_Fixtures.Run (Root, "git commit -qm c1");
      --  A patch that changes b -> B, saved to a file; restore f afterward.
      Write_File (Root, "f", "a" & LF & "B" & LF & "c" & LF);
      Write_File (Root, "pf.diff", Commands.Capture (Root, "git diff"));
      Commands.Run (Root, "git checkout -q -- f");

      --  Dirty worktree: version must REFUSE (non-zero), leave nothing staged,
      --  and leave the working tree untouched.
      declare
         Dirty : constant String := "a" & LF & "b" & LF & "c" & LF & "DIRTY" & LF;
      begin
         Write_File (Root, "f", Dirty);
         Commands.Run (Root, CLI & " apply --index pf.diff", Expect_Failure => True);
         Assert (Commands.Capture (Root, "git diff --cached --name-only") = "", "index changed");
         Assert (Project_Tools.Files.Read_Raw_File (Root & "/f") = Dirty, "dirty file changed");
      end;

      --  Clean worktree: the same patch must apply and stage (exit 0).
      Commands.Run (Root, "git checkout -q -- f");
      Commands.Run (Root, CLI & " apply --index pf.diff");
      Assert (Commands.Capture (Root, "git diff --cached --name-only") = "f" & LF, "patch was not staged");

      --  --cached is exempt from the precondition even on a dirty worktree.
      Commands.Run (Root, "git reset -q");
      Write_File (Root, "f", "a" & LF & "b" & LF & "c" & LF & "DIRTY2" & LF);
      Commands.Run (Root, CLI & " apply --cached pf.diff");
      Assert (Commands.Capture (Root, "git diff --cached --name-only") = "f" & LF, "cached patch was not staged");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Apply_Index_Precondition_Matches_Git;

   --  Regression: `clean -fd` must NOT delete a nested git repository (a
   --  directory holding a `.git`); git preserves it and needs -ff. version
   --  used to remove it -- silent data loss of a whole embedded repo.
   procedure Clean_Nested_Repo_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      procedure Rebuild is
      begin
         Commands.Run (Root, "rm -rf sub plain");
         Commands.Run (Root, "git init -q sub");
         Write_File (Root, "sub/inner", "y");
         Ada.Directories.Create_Directory (Root & "/plain");
         Write_File (Root, "plain/u", "z");
      end Rebuild;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "tracked", "x" & LF);
      Version.Git_Fixtures.Run (Root, "git add tracked");
      Version.Git_Fixtures.Run (Root, "git commit -qm c1");

      --  Dry-run output must match git byte-for-byte (nested repo absent).
      --  git localizes "Would remove", so pin the locale for the comparison.
      Rebuild;
      Version.Git_Fixtures.Compare (Root, CLI, "clean -fdn");

      --  A real -fd preserves the nested repo, removing only the plain dir.
      Rebuild;
      Version.Git_Fixtures.Run (Root, CLI & " clean -fd");
      Version.Git_Fixtures.Run (Root, "test -d sub/.git");
      Version.Git_Fixtures.Run (Root, "test ! -d plain");

      --  Doubled force (-ff) does remove the nested repo, as git does.
      Rebuild;
      Version.Git_Fixtures.Run (Root, CLI & " clean -ffd");
      Version.Git_Fixtures.Run (Root, "test ! -e sub");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Clean_Nested_Repo_Matches_Git;

   --  Regression: `archive` streams the tar to stdout (git parity) instead of
   --  writing an archive.tar file, and the tar is byte-identical to git's --
   --  entry order (recursive tree order, not dirs-first), mode (tar.umask),
   --  mtime (commit time), owner (root), and 20-block padding all match.
   procedure Archive_Byte_Identical_To_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      --  A tree exercising nested dirs, an executable, and a symlink.
      Ada.Directories.Create_Path (Root & "/d/e");
      Ada.Directories.Create_Directory (Root & "/sub");
      Write_File (Root, "r", "r" & LF);
      Write_File (Root, "d/e/z", "x" & LF);
      Write_File (Root, "d/nested", "y" & LF);
      Write_File (Root, "ex", "mode fixture" & LF);
      Write_File (Root, "sub/a", "q");
      Commands.Run (Root, "chmod +x ex");
      Commands.Run (Root, "ln -s r lnk");
      Commands.Run (Root, "git add -A");
      Commands.Run (Root, "git update-index --chmod=+x ex");
      Commands.Run (Root, "git commit -qm c1");

      --  Streamed (no --output): byte-identical to git, and no stray file.
      Commands.Compare (Root, CLI, "archive HEAD");
      Assert (not Ada.Directories.Exists (Root & "/archive.tar"), "unexpected default archive");

      --  With a multi-level --prefix, also byte-identical.
      Assert
        (Commands.Capture (Root, CLI & " archive HEAD --prefix p/q/")
         = Commands.Capture (Root, "git archive --prefix=p/q/ HEAD"), "archive prefix");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Archive_Byte_Identical_To_Git;

   --  Regression: `notes add` must not clobber an existing note. git errors
   --  (exit 1) and keeps the old note unless -f is given, and announces the
   --  overwrite on stderr when it is. version had no -f and silently replaced.
   procedure Notes_Add_Overwrite_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Ada.Directories.Set_Directory (Root);
      --  Identical content and pinned dates give both repos the same commit
      --  id, so the two tools' messages compare byte-for-byte. git localizes
      --  them, hence LC_ALL=C throughout.
      Seed_Pair (Root);

      --  Adding over an existing note: same stderr, same exit 1, note intact.
      Commands.Run (Root & "/g", "git notes add -m first");
      Commands.Run (Root & "/v", CLI & " notes add -m first");
      Check_Notes (Root, CLI, "notes add -m second", "first", 1);

      --  With -f both overwrite, exit 0, and report the clobber identically.
      Check_Notes (Root, CLI, "notes add -f -m third", "third", 0);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Notes_Add_Overwrite_Matches_Git;

   --  Regression: fast-import stream parity. A commit that omits `author`
   --  defaults it to the committer (version wrote a literal empty `author `
   --  line -> corrupt commit), and an `M` line's short octal modes (644/755)
   --  mean regular files -- version read them as gitlinks (160000), silently
   --  importing every file as a broken submodule.
   procedure Fast_Import_Stream_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      --  No `author` line, and the short mode spellings git documents.
      Stream : constant String :=
        "blob" & LF & "mark :1" & LF & "data 2" & LF & "x" & LF & LF
        & "blob" & LF & "mark :2" & LF & "data 2" & LF & "y" & LF & LF
        & "commit refs/heads/master" & LF & "mark :3" & LF
        & "committer Test <test@example.com> 1700000000 +0000" & LF
        & "data 3" & LF & "c1" & LF & "M 644 :1 f" & LF & "M 755 :2 s" & LF & LF;
      procedure Import (Dir, Tool : String) is
      begin
         declare
            Path : constant String := Root & "/" & Dir;
         begin
            Commands.Run (Root, "git init -q " & Dir);
            Configure_User (Path);
            Commands.Run (Path, Tool, Input => Project_Tools.Files.Read_Raw_File (Root & "/s.fi"));
         end;
      end Import;
   begin
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "s.fi", Stream);
      Import ("g", "git fast-import --quiet");
      Import ("v", CLI & " fast-import");

      --  The whole commit must be byte-identical: same modes, same tree,
      --  same author-defaulted-to-committer, therefore the same commit id.
      Check_Import (Root, "g", "v", Compare_Commit => True);

      --  The author line is really the committer, not an empty `author `.
      Assert
        (Ada.Strings.Fixed.Index
           (Commands.Capture (Root, "git -C v cat-file -p refs/heads/master"),
            LF & "author Test <test@example.com> 1700000000 +0000" & LF) > 0, "missing default author");

      --  A mode outside the set git accepts is refused, not imported.
      declare
         Bad : String := Stream;
         Pos : constant Positive := Ada.Strings.Fixed.Index (Bad, "644");
      begin
         Bad (Pos .. Pos + 2) := "999";
         Commands.Run (Root, "git init -q b");
         Commands.Run (Root & "/b", CLI & " fast-import", Input => Bad, Expect_Failure => True);
         Commands.Run (Root & "/b", "git rev-parse --quiet --verify refs/heads/master", Expect_Failure => True);
      end;

      --  `inline` file data (content in the stream, no mark) imports to the
      --  same commit as git's; version used to read `inline` as an object id.
      Write_File
        (Root, "s.fi", "commit refs/heads/master" & LF & "committer Test <test@example.com> 1700000000 +0000"
         & LF & "data 3" & LF & "c1" & LF & "M 644 inline f" & LF & "data 2" & LF & "x" & LF
         & "M 755 inline s" & LF & "data 2" & LF & "y" & LF & LF);
      Import ("gi", "git fast-import --quiet");
      Import ("vi", CLI & " fast-import");
      Check_Import (Root, "gi", "vi");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Fast_Import_Stream_Matches_Git;

   --  Regression: `checkout <branch>` must attach HEAD to the branch, not
   --  detach at the raw commit. version used to always write the bare commit
   --  id into HEAD, so any commit made after `checkout <branch>` was orphaned
   --  (the branch never moved). A non-branch revision still detaches.
   procedure Checkout_Branch_Attaches_Head_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Ada.Directories.Set_Directory (Root);
      --  Two identical repos, each with two commits and a branch `feature`
      --  at the first. Pinned dates keep the commit ids equal across g and v.
      Seed_Pair (Root, Feature => True);

      --  Checking out the branch attaches HEAD symbolically in both tools and
      --  prints the same line.
      Commands.Run (Root & "/g", "git checkout feature");
      Assert
        (Ada.Strings.Fixed.Index
           (Commands.Capture (Root & "/v", CLI & " checkout feature", Merge => True),
            "Switched to branch 'feature'") > 0, "branch switch message");
      for Side of Sides loop
         Assert (File_Text (Root & "/" & Side, ".git/HEAD") = "ref: refs/heads/feature", "attached HEAD");
      end loop;

      --  The data-loss guard: a commit made now lands on `feature`, and the
      --  branch ref advances -- it is not orphaned. Both tools must agree.
      for Side of Sides loop
         declare
            Path : constant String := Root & "/" & Side;
         begin
            Write_File (Path, "f", "a" & LF & "c" & LF);
            Commands.Run (Path, "git add f");
            Commands.Run (Path, "env GIT_AUTHOR_DATE='1700000100 +0000' GIT_COMMITTER_DATE='1700000100 +0000'"
                   & " git commit -qm c3");
            Assert (Commands.Capture (Path, "git rev-parse feature")
                    = Commands.Capture (Path, "git rev-parse HEAD"), "branch tip");
            Assert (Commands.Capture (Path, "git symbolic-ref HEAD") = "refs/heads/feature" & LF, "HEAD ref");
         end;
      end loop;

      --  A non-branch revision (a raw commit id) still detaches, as git does.
      declare
         Id : constant String := Commands.Capture (Root, "git -C v rev-parse HEAD~1");
      begin
         Commands.Run (Root & "/v", CLI & " checkout " & Id (1 .. Id'Last - 1));
         Assert (Project_Tools.Files.Read_Raw_File (Root & "/v/.git/HEAD") = Id, "detached HEAD");
         Commands.Run (Root & "/v", "git symbolic-ref -q HEAD", Expect_Failure => True);
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Checkout_Branch_Attaches_Head_Matches_Git;

   --  Regression: config value quoting/escaping and multivar unset. version
   --  wrote values raw (a `#`, `;`, quote or edge whitespace corrupted the
   --  value on the next read) and `unset` deleted every value of a multivar.
   procedure Config_Quoting_And_Unset_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  For each awkward value, version's raw config bytes and the value git
      --  reads back from version's file must both match git's own.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Config_Values);

      --  unset of a multivar: warn, exit 5, leave both values; single unset ok.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Config_Unset);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Config_Quoting_And_Unset_Matches_Git;

   --  Regression: commit-tree joined repeated -m as paragraphs (was dropping
   --  all but the last); mktree rejects malformed / type-mismatched input
   --  (was silently dropping lines and coercing types into a corrupt tree).
   procedure Commit_Tree_And_Mktree_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  commit-tree with two -m: same commit id as git (identical body).
      Integration_Scenarios.Run (Root, Integration_Scenarios.Commit_Paragraphs);

      --  mktree: a malformed line and a type/mode mismatch each abort with
      --  git's message and exit 128; a valid line yields git's tree id.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Tree_Validation);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Commit_Tree_And_Mktree_Matches_Git;

   --  Regression: fast-export/fast-import parity. fast-export dropped
   --  lightweight tags and emitted short refs verbatim; fast-import, on a
   --  second `commit` with no `from`, orphaned history and dropped files.
   procedure Fast_Export_Import_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  fast-export --all (lightweight + annotated tags) and a short ref
      --  must be byte-identical to git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Export_Refs);

      --  fast-import: a second commit with no `from` inherits the ref tip as
      --  parent and keeps earlier files -- same head oid as git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Import_Without_From);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Fast_Export_Import_Matches_Git;

   --  Regression: index-pack --keep writes the .keep file; merge-file refuses
   --  binary content (both were silent no-ops / data corruption before).
   procedure Index_Pack_Keep_And_Merge_File_Binary
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Pack_Keep);

      --  merge-file on binary content: git and version agree byte-for-byte
      --  (message + exit) and leave the current file untouched.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Binary_Merge);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Index_Pack_Keep_And_Merge_File_Binary;

   --  Regression: merge-resolve refuses a dirty index; merge-recursive folds
   --  multiple bases into a virtual ancestor so the conflicted index (stage-1
   --  virtual-base blob included) byte-matches git on a criss-cross history.
   procedure Merge_Backends_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  merge-recursive on a criss-cross (two-merge-base) history: the
      --  conflicted index -- including the stage-1 virtual-ancestor blob --
      --  must be identical between git and version. `build` takes a target
      --  directory and the merge-recursive tool to exercise.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Recursive_Base);

      --  merge-resolve with a staged change refuses (exit 2, git's message)
      --  and preserves the staged file.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Staged_Merge);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Merge_Backends_Match_Git;

   --  Regression: assorted correctness fixes -- describe no longer aborts on a
   --  merge commit, init --bare drops core.logallrefupdates, notes writes
   --  git's commit message, and config unset of a missing key exits 5 silent.
   procedure Correctness_Batch_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  describe on a history with a merge commit: byte-identical to git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Describe_Merge);

      --  init --bare omits core.logallrefupdates, as git does.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Bare_Reflog);

      --  notes add writes git's exact notes-commit message.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Notes_Subject);

      --  config unset of a missing key: exit 5, no output.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Missing_Config);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Correctness_Batch_Matches_Git;

   --  Regression: mktag runs git's strict fsck. A well-formed tag writes the
   --  same object id as git; each malformation is rejected with git's exact
   --  two-line message and exit 128 (was silently written as a real tag).
   procedure Mktag_Fsck_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  Each case: git and version must agree on stdout/stderr and exit.
      --  $H is a valid tagger header line; the loop substitutes the tagger
      --  and tag-name fields to exercise the five fsck failures plus valid.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Tag_Checks); --  badTagName

      --  Valid mktag writes git's exact object id.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Tag_Write);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mktag_Fsck_Matches_Git;

   --  Regression: grep collapses a binary file to "Binary file <p> matches"
   --  (was dumping raw NUL bytes); count-objects -H humanises the size (was
   --  "N kilobytes"); diff shows mode changes for a chmod, worktree and
   --  --cached, pure and alongside content (was empty / missing headers).
   procedure Grep_Count_Diff_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  grep on a binary + a text file: default/-n/-c/-l all match git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Binary_Grep);

      --  diff mode changes: pure chmod (worktree and staged) and chmod with
      --  content, each byte-identical to git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Mode_Diff);      --  +content

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Grep_Count_Diff_Match_Git;

   --  Regression: ls-files -m now includes worktree-deleted files, and the raw
   --  diff-files/diff-index plumbing reports a working-tree mode change (chmod)
   --  with git's exact record (they saw only content changes before).
   procedure Ls_Files_Raw_Diff_Mode_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  ls-files -m lists a worktree-modified AND a worktree-deleted file.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Modified_Files);

      --  Raw diff-files and diff-index report the chmod (pure and with
      --  content) exactly as git, and don't regress content-only/deletion.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Raw_Mode);                            --  deletion

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Ls_Files_Raw_Diff_Mode_Match_Git;

   --  Regression: bisect refuses when a good rev is not an ancestor of the bad
   --  rev (was silently reporting a bogus first-bad-commit); cat-file honours
   --  -z, reading NUL-separated requests (was one malformed object name).
   procedure Bisect_Catfile_Z_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  Swapped good/bad: version and git both refuse with the same message
      --  and exit 1; a normal bisect still starts.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Bisect_Order);

      --  cat-file --batch-check -z: NUL-separated requests, output matches git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Batch_Nul);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Bisect_Catfile_Z_Match_Git;

   --  Regression: hash-object/get-tar-commit-id die (exit 128, git's message)
   --  on bad input; init is idempotent (a second init succeeds); merge-tree
   --  honours --allow-unrelated-histories and otherwise refuses like git.
   procedure Plumbing_Errors_And_Init_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  hash-object on a missing file and get-tar-commit-id on junk: version
      --  prints git's exact (English) fatal message and exits 128, and git
      --  exits 128 too. (git localizes the text; version does not, so we
      --  assert version's literal output and only compare git's exit code.)
      Integration_Scenarios.Run (Root, Integration_Scenarios.Missing_Input);

      --  hash-object hashes EVERY file operand (one id per line), not just the
      --  first, and dies (exit 128) at the first unopenable file after emitting
      --  the ids of the files before it -- matching git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Hash_Files);

      --  init is idempotent: a second init succeeds (exit 0) and leaves the
      --  repo intact.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Reinit);

      --  merge-tree refuses unrelated histories, matching git, and merges
      --  with --allow-unrelated-histories to git's exact tree id.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Unrelated_Trees);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Plumbing_Errors_And_Init_Match_Git;

   --  Regression: check-ignore rejects an empty pathspec and a path resolving
   --  outside the repository (git exit 128), instead of silently treating
   --  them as not-ignored. version's messages are asserted in English (git
   --  localizes them; we compare only git's exit code).
   procedure Check_Ignore_Path_Errors_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Ignore_Errors);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Check_Ignore_Path_Errors_Match_Git;

   --  Regression: check-ref-format --branch rejects HEAD and a leading "-"
   --  (exit 128) but accepts @ and ordinary names, matching git's exit codes;
   --  diff-tree prints nothing for a merge commit by default.
   procedure Check_Ref_Format_And_Diff_Tree_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  --branch exit codes match git for a range of names (git localizes
      --  the message text, so only the exit status is compared).
      Integration_Scenarios.Run (Root, Integration_Scenarios.Ref_Names);

      --  diff-tree on a merge commit prints nothing by default, like git.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Merge_Diff);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Check_Ref_Format_And_Diff_Tree_Match_Git;

   --  Regression: mv accepts a directory source -- it renames every tracked
   --  file under it (index byte-identical to git) and removes the emptied
   --  directory, for both a plain rename and a move into an existing dir.
   procedure Mv_Directory_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      --  `build` sets up an identical repo, runs the mv $1, and prints the
      --  tracked file list plus whether the source dir still exists.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Move_Path);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mv_Directory_Matches_Git;

   --  Regression: <rev>^0 peels to the commit (rev-parse/name-rev);
   --  checkout-index reports a path not in the index (exit 1) yet still
   --  checks out the present paths; diff-files -p prints the unified diff.
   procedure Rev_Zero_Checkout_Index_Diff_Files_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Rev_Zero);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Rev_Zero_Checkout_Index_Diff_Files_Match_Git;

   --  Regression: `diff <rev>` diffs that tree against the working tree (was
   --  treated as a pathspec, printing nothing); `diff-index -p` prints the
   --  unified diff against the working tree, and `-p --cached` against the
   --  index.  All byte-compared with git.
   procedure Diff_Rev_And_Diff_Index_Patch_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Diff_Patch);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Diff_Rev_And_Diff_Index_Patch_Match_Git;

   --  Regression: format-patch emits git's mbox byte-for-byte -- the diffstat
   --  and summary block after "---", the body running straight into "---", the
   --  -<n> form (last n non-merge commits, root-inclusive), a blank line
   --  between consecutive patches but none after the last, and no spurious
   --  trailing newline.  Compared as raw bytes (git's own version number in the
   --  trailer is normalised away).
   procedure Format_Patch_Mbox_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      --  Normalise the "-- \n<git version>" trailer, which is git's own.
      --  Git for Windows spells its version 2.55.0.windows.5, so the
      --  pattern has to allow that suffix or only one side is normalised.
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Mail_Patch);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Format_Patch_Mbox_Matches_Git;

   --  Regression: rename detection. git pairs deletions with creations and
   --  reports "similarity index"/"rename from"/"rename to", the `a => b` (and
   --  brace-compressed `d/{a => b}`) stat names, R<nnn> in --name-status, and
   --  honours -M/--no-renames/diff.renames. A mode-only change must still be
   --  reported as a change by --stat and --name-status.
   procedure Diff_Renames_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Rename_Diff);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Diff_Renames_Match_Git;

   --  Regression: format-patch implies git's --binary, so a binary change
   --  travels as an appliable `GIT binary patch` (full index, literal blocks,
   --  forward then reverse) instead of a "Binary files ... differ" line. The
   --  deflated payload is deliberately NOT compared to git's -- a zlib stream
   --  is not canonical -- so this asserts what matters: git can apply what we
   --  write, and the resulting blob is identical.
   procedure Format_Patch_Binary_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Binary_Patch);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Format_Patch_Binary_Matches_Git;

   --  Regression: every timestamp version writes must be real Unix time.
   --  `Ada.Calendar.Time_Of (1970, 1, 1)` builds the epoch in the LOCAL zone,
   --  so `Clock - Epoch` was short by the zone's 1970 UTC offset and every
   --  commit, tag and reflog entry landed in the future (an hour, in central
   --  Europe). Compare version's own stamp against the system clock.
   procedure Commit_Timestamp_Is_Unix_Time
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Commit_Date);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Commit_Timestamp_Is_Unix_Time;

   --  Regression: a repo-local config write must not drag the user's global
   --  config into the repository. Replace_Section/Remove_Section read the
   --  MERGED config (system + global + local) and wrote it back to the local
   --  file, so `clone` (which sets remote.origin.* and branch.*) copied the
   --  whole of ~/.gitconfig -- identity, credential helpers and all -- into
   --  every clone, twice. Also checks git's section framing (no blank line).
   procedure Clone_Config_Excludes_Global
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Clone_Config);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Clone_Config_Excludes_Global;

   --  Regression: mailsplit. A directory operand is a Maildir (cur/ then new/,
   --  dotfiles skipped, filenames in git's natural order so "2" precedes
   --  "10") -- feeding one to Read_Binary_File previously exhausted the heap.
   --  Every CRLF line ending becomes LF unless --keep-cr, an empty mailbox is
   --  an error, and a mailbox whose first line is not a "From " line is
   --  "corrupt mailbox" unless -b.
   procedure Mailsplit_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Mail_Split);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mailsplit_Matches_Git;

   --  Regression: name-rev walked first-parent history only, so a commit
   --  reachable solely through a merge's second parent could not be named
   --  "<tip>^2" -- it fell back to a branch name, or to "undefined" under
   --  --tags. Ported git's name-rev (multi-parent walk, merge-traversal
   --  weighting, tag-and-age tip ordering) in Version.Name_Rev.
   procedure Name_Rev_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Names);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Name_Rev_Matches_Git;

   --  Regression: a filename holding a control character. Reading a tree that
   --  contained one raised "path contains control character" (a write-side
   --  safety check applied to a read path), so ls-files -m failed outright
   --  with exit 1 where git lists normally. git also C-quotes such a path on
   --  output; we printed the raw bytes.
   procedure Ls_Files_Control_Chars_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      --  Known gap, not a question about git: Ada.Directories.Start_Search
      --  composes and *validates* every entry name it lists, and on a host
      --  that forbids a control character in a name that raises for the
      --  whole directory -- so a repository holding such a file cannot be
      --  walked at all there, where git lists it happily. git's own suite
      --  gates these cases on a FUNNYNAMES prerequisite for the same
      --  reason: what the host cannot do is not what the tool got wrong.
      if Version.Platform.Native_Path_Separator = '\' then
         return;
      end if;

      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Control_Paths);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Ls_Files_Control_Chars_Match_Git;

   --  Regression: a conflicted cherry-pick left no state git could read --
   --  no stage 1/2/3 entries, no CHERRY_PICK_HEAD, no MERGE_MSG -- so
   --  `git status` reported a plain modification instead of "UU". And a pick
   --  that turns out to be empty (already applied) recorded an empty commit
   --  and exited 0, where git refuses and pauses.
   procedure Cherry_Pick_Conflict_State_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Pick_Conflict);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Cherry_Pick_Conflict_State_Matches_Git;

   --  Regression: two merge behaviours. `merge --no-commit` cannot stop a
   --  fast-forward -- there is no merge commit to withhold, so git moves the
   --  branch; we used to leave HEAD put, write MERGE_HEAD and stage the
   --  change. And the merge-recursive/merge-tree backends reported a path
   --  deleted on one side as a content conflict instead of naming the
   --  modify/delete.
   procedure Merge_No_Commit_And_Modify_Delete_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Pending_Merge);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Merge_No_Commit_And_Modify_Delete_Match_Git;

   --  Regression: a checked-out executable took only the owner exec bit
   --  (744 under umask 022, 764 under 002) because the checkout path used
   --  GNAT.OS_Lib.Set_Executable. git creates the file 0777 & ~umask, so it
   --  is 755 and 775 respectively. Non-executables already matched.
   procedure Checkout_Exec_Bits_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Checkout_Modes);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Checkout_Exec_Bits_Match_Git;

   --  Regression: interpret-trailers. A new trailer landed after the "---"
   --  patch divider instead of in the trailer block before it; --unfold left
   --  continuation lines folded in whole-message output (it only worked under
   --  --only-trailers) and did not strip a leading tab; and the blank
   --  separator line git always emits was missing when no trailer was added.
   procedure Interpret_Trailers_Edge_Cases_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Trailer_Edges);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Interpret_Trailers_Edge_Cases_Match_Git;

   --  Regression: pathspec handling in two plumbing commands. `diff-files`
   --  ignored its pathspec operands entirely and reported every changed file.
   --  `ls-tree` matched path operands as globs, so `*.txt` listed files git
   --  does not, and could not resolve a nested path like `d/sub` without -r
   --  because it only ever enumerated the top level.
   procedure Diff_Files_And_Ls_Tree_Pathspecs_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Tree_Paths);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Diff_Files_And_Ls_Tree_Pathspecs_Match_Git;

   --  Regression: ls-remote ignored --refs (it still printed HEAD and the
   --  peeled "^{}" entries git suppresses) and never matched its pattern
   --  operands, returning nothing for `ls-remote <repo> v1*`. git turns each
   --  pattern into "*/<pattern>" and wildmatches it against "/<refname>",
   --  where `*` crosses slashes -- and matches the full name, so a pattern
   --  ending before "^{}" excludes the peeled line.
   procedure Ls_Remote_Refs_And_Patterns_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Remote_Refs);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Ls_Remote_Refs_And_Patterns_Match_Git;

   --  Regression: `credential fill` accepted a record that cannot identify
   --  what it is for -- no host, or no protocol -- and exited 0 having echoed
   --  the partial input back. git dies with exit 128, checking host first.
   procedure Credential_Fill_Validation_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Credential_Input);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Credential_Fill_Validation_Matches_Git;

   --  Regression: merge-index exit statuses. git dies (128) at the first
   --  failing merge program, but under -q exits 1 silently; with -o it runs
   --  every path and then dies, or under -q exits with the failure count. It
   --  also refuses a named path that is not unmerged. version exited 128 for
   --  -q, 1 for -o, and silently succeeded on a missing path.
   procedure Merge_Index_Exit_Codes_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Fixture_Programs.Install ("fail-merge", Fixture_Programs.Reject);
      Integration_Scenarios.Run (Root, Integration_Scenarios.Merge_Exit);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Merge_Index_Exit_Codes_Match_Git;

   --  Regression: a plain `fetch <remote>` never wrote .git/FETCH_HEAD, so
   --  anything reading it (fmt-merge-msg, scripted merges, `merge FETCH_HEAD`)
   --  saw nothing. Only the explicit-ref form recorded it. git writes one line
   --  per fetched branch, marking the current branch's upstream for-merge and
   --  listing it first.
   procedure Fetch_Head_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Fetch_Head);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Fetch_Head_Matches_Git;

   --  Regression: index-pack. `-o <file>` wrote the requested index *and*
   --  left a stray one beside the pack, and `--stdin` printed a bare checksum
   --  where git prefixes it with "pack\t" (the caller cannot know the pack's
   --  name otherwise).
   procedure Index_Pack_Output_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Pack_Output);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Index_Pack_Output_Matches_Git;

   --  Regression: mailinfo left RFC 2047 encoded-words raw ("=?UTF-8?Q?..?="
   --  in Author and Subject), stripped only the first leading bracket group,
   --  kept a leading "Re:", and printed an empty "Date:" line git omits.
   --  Base64 words additionally overflowed the decoder's accumulator.
   procedure Mailinfo_Headers_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Mail_Headers);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mailinfo_Headers_Match_Git;

   --  Regression: difftool compared HEAD against the working tree in both
   --  modes. git compares the index against the working tree, and under
   --  --cached HEAD against the index -- so a staged-then-modified file was
   --  shown with the wrong pair of sides either way.
   procedure Difftool_Sides_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Diff_Tool);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Difftool_Sides_Match_Git;

   --  Regression: check-attr treated every leading operand as an attribute
   --  name, guessing where the paths began by testing which operands named an
   --  existing file. git is simpler: without `--` the first operand is the one
   --  attribute and everything after it is a path (existing or not); with
   --  `--`, everything before it is an attribute.
   procedure Check_Attr_Operands_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Attribute_Operands);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Check_Attr_Operands_Match_Git;

   --  Regression: for-each-repo ran the command in every configured
   --  repository even after one failed. git stops at the first failure and
   --  exits with that command's status, so a scripted sweep does not keep
   --  going after something has already gone wrong.
   procedure For_Each_Repo_Stops_On_Failure
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Repo_Stop);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end For_Each_Repo_Stops_On_Failure;

   --  Regression: fmt-merge-msg wrote "of <url>" once per kind and joined the
   --  kinds with "; ", so a branch and a tag from one remote read
   --  "branch 'a' of U; tag 't' of U" where git writes
   --  "branch 'a', tag 't' of U". A description that is just a URL (a HEAD
   --  fetch) produced no output at all.
   procedure Fmt_Merge_Msg_Grouping_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Merge_Groups);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Fmt_Merge_Msg_Grouping_Matches_Git;

   --  Regression: `commit-graph write` wrote a graph from the refs even with
   --  no packs, where git's plain form reads the pack indexes and so writes
   --  nothing (only --reachable walks refs). And `maintenance run
   --  --task=pack-refs` / `--task=commit-graph` were stubs that did nothing,
   --  although version has both capabilities.
   procedure Commit_Graph_And_Maintenance_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Commit_Graph);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Commit_Graph_And_Maintenance_Match_Git;

   --  Regression: `hook run` only looked in .git/hooks, so hooks declared in
   --  configuration (hook.<id>.event / hook.<id>.command) never ran -- git
   --  runs those first, in config order, then the hookdir hook, and a failing
   --  one supplies the exit status. `mktree` also accepted a blank line
   --  outside batch mode and wrote a tree, where git rejects the input.
   procedure Hook_Run_And_Mktree_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Hook_Config);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Hook_Run_And_Mktree_Match_Git;

   --  Regression: `lfs pointer` appended a newline the pointer must not have
   --  (Ada.Text_IO.Put leaves the runtime mid-line and GNAT terminates it at
   --  exit), which changes the bytes the pointer's object id is computed over.
   --  `lfs status --porcelain` was accepted and ignored, printing the human
   --  form instead of git-lfs's short one.
   procedure Lfs_Pointer_And_Status_Match_Git_Lfs
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Lfs_Pointer);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Lfs_Pointer_And_Status_Match_Git_Lfs;

   --  Regression: `multi-pack-index verify` checked only the trailing
   --  checksum, so a structurally corrupt file whose hash had been recomputed
   --  passed silently -- exactly the shape a broken writer produces. It also
   --  covers `bundle create --all`, which bundled only the branches and left
   --  every tag (and HEAD) out.
   procedure Midx_Verify_And_Bundle_All_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Multi_Index);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Midx_Verify_And_Bundle_All_Match_Git;

   --  Regression: `filter-branch --subdirectory-filter` kept commits that
   --  never touched the subdirectory, so the rewritten history carried empty
   --  commits git prunes (it remaps them onto their ancestor). Also: a repack
   --  now refreshes objects/info/packs and the commit-graph, as git's gc does.
   procedure Filter_Branch_And_Repack_Artifacts_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Filter_History);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Filter_Branch_And_Repack_Artifacts_Match_Git;

   --  Byte-oracle the remaining plumbing: var, count-objects, rev-parse @{n},
   --  name-rev, and for-each-ref %(upstream).
   procedure Extra_Plumbing_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      procedure Oracle (Cmd : String) is
      begin
         Version.Git_Fixtures.Compare (Root, CLI, Cmd);
      end Oracle;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f.txt", "one" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Write.Save ("c1");
      Version.Git_Fixtures.Run (Root, "git tag -a v1.0 -m rel");
      Write_File (Root, "f.txt", "two" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Write.Save ("c2");
      Write_File (Root, "f.txt", "three" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Write.Save ("c3");
      --  An upstream for %(upstream).
      Version.Git_Fixtures.Run (Root, "git remote add origin /tmp/x.git");
      Version.Git_Fixtures.Run (Root, "git config branch.main.remote origin");
      Version.Git_Fixtures.Run (Root, "git config branch.main.merge refs/heads/main");

      Oracle ("count-objects");
      Oracle ("rev-parse HEAD@{0}");
      Oracle ("rev-parse HEAD@{1}");
      Oracle ("rev-parse @{2}");
      Oracle ("name-rev HEAD");
      Oracle ("name-rev v1.0");
      Oracle ("name-rev --tags HEAD");
      Oracle ("for-each-ref"
              & " --format='%(refname:short) %(upstream) %(upstream:short)'"
              & " refs/heads");
      --  var with a fixed raw date so the identity is reproducible.
      Integration_Scenarios.Run (Root, Integration_Scenarios.Author_Ident);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Extra_Plumbing_Matches_Git;

   --  `diff --name-only`/`--name-status` (with add/delete/modify) match git.
   procedure Diff_Name_Only_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "keep.txt", "l1" & LF & "l2" & LF);
      Write_File (Root, "gone.txt", "x" & LF);
      Version.Git_Fixtures.Run (Root, "git add keep.txt gone.txt");
      Version.Write.Save ("c1");
      Write_File (Root, "keep.txt", "l1" & LF & "CHG" & LF);  --  modify
      Write_File (Root, "added.txt", "new" & LF);            --  add
      Version.Git_Fixtures.Run (Root, "rm gone.txt");         --  delete
      Version.Git_Fixtures.Run (Root, "git add -A");
      Version.Write.Save ("c2");

      Version.Git_Fixtures.Compare (Root, CLI, "diff --name-only HEAD~1 HEAD");
      Version.Git_Fixtures.Compare (Root, CLI, "diff --name-status HEAD~1 HEAD");
      --  The full unified diff must be byte-identical too: the LCS must keep
      --  the unchanged middle line as context (minimal, Myers-like) rather
      --  than deleting and re-adding it.
      Version.Git_Fixtures.Compare (Root, CLI, "diff HEAD~1 HEAD");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Diff_Name_Only_Matches_Git;

   --  `cat-file --batch-check --batch-all-objects` must enumerate every object
   --  (loose AND packed) in git's oid order. Exercises the pack-index reader.
   procedure Cat_File_Batch_All_Objects_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "a.txt", "hello" & LF);
      Version.Git_Fixtures.Run (Root, "git add a.txt");
      Version.Write.Save ("c1");
      Version.Git_Fixtures.Run (Root, "git tag -a v1 -m rel");
      Write_File (Root, "b.txt", "world" & LF);
      Version.Git_Fixtures.Run (Root, "git add b.txt");
      Version.Write.Save ("c2");
      --  Pack everything, then add a loose object, so the enumeration must
      --  merge packed and loose ids.
      Version.Git_Fixtures.Run (Root, "git repack -adq");
      Write_File (Root, "c.txt", "loose" & LF);
      Version.Git_Fixtures.Run (Root, "git add c.txt");
      Version.Write.Save ("c3");

      Version.Git_Fixtures.Compare (Root, CLI, "cat-file --batch-check --batch-all-objects");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Cat_File_Batch_All_Objects_Matches_Git;

   --  Regression: `mv FILE DIR/` (trailing slash) and `mv FILE DIR` (bare)
   --  must both move the file into the directory, matching git. The trailing
   --  slash previously produced a "DIR//FILE" path and moved nothing.
   procedure Mv_Into_Directory_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "a.txt", "a" & LF);
      Write_File (Root, "b.txt", "b" & LF);
      Version.Git_Fixtures.Run (Root, "git add a.txt b.txt");
      Version.Write.Save ("first");
      Version.Git_Fixtures.Run (Root, "mkdir sub");

      --  Trailing slash and bare directory forms.
      Version.Git_Fixtures.Run (Root, CLI & " mv a.txt sub/");
      Version.Git_Fixtures.Run (Root, CLI & " mv b.txt sub");

      Assert
        (Version.Git_Fixtures.Capture (Root, "git ls-files") = "sub/a.txt" & LF & "sub/b.txt" & LF, "moved paths");
      Version.Git_Fixtures.Run (Root, "test ! -e a.txt");
      Version.Git_Fixtures.Run (Root, "test ! -e b.txt");
      Version.Git_Fixtures.Run (Root, "test -e sub/a.txt");
      Version.Git_Fixtures.Run (Root, "test -e sub/b.txt");
      Version.Git_Fixtures.Run (Root, "git fsck --strict");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mv_Into_Directory_Matches_Git;

   --  Regression: `version blame` default output must match `git blame`
   --  byte-for-byte (boundary "^" marker, author/date columns, and padding).
   procedure Blame_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      --  Two authors across two commits, and >9 lines, exercise the author
      --  column padding, the boundary caret, and line-number alignment.
      Version.Git_Fixtures.Run (Root, "git config user.name alice");
      Write_File
        (Root, "f.txt",
         "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF
         & "l6" & LF & "l7" & LF & "l8" & LF & "l9" & LF & "l10" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Git_Fixtures.Run (Root, "env GIT_AUTHOR_DATE='2020-01-01T00:00:00 +0000' git commit -q -m c1");
      Version.Git_Fixtures.Run (Root, "git config user.name bob");
      Write_File
        (Root, "f.txt",
         "l1" & LF & "l2" & LF & "CHG" & LF & "l4" & LF & "l5" & LF
         & "l6" & LF & "l7" & LF & "l8" & LF & "l9" & LF & "l10" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Git_Fixtures.Run (Root, "env GIT_AUTHOR_DATE='2021-06-15T12:30:45 +0200' git commit -q -m c2");

      Version.Git_Fixtures.Compare (Root, CLI, "blame f.txt");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Blame_Matches_Git;

   --  `switch` mutates HEAD, so it can't be diffed in place. Build two
   --  byte-identical repos (fixed author + committer dates => identical
   --  hashes), run the same switch sequence through git and through version,
   --  and require the accumulated stdout to match exactly -- covering the new
   --  branch, "-" previous-branch, existing branch, --detach, and the
   --  "Previous HEAD position was" line emitted when leaving a detached HEAD.
   procedure Switch_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Switch_Branch);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Switch_Matches_Git;

   --  `hook run` streams the hook's stdout/stderr and propagates its exit
   --  code; a missing hook errors with exit 1 unless --ignore-missing. Assert
   --  each against git in the same repo (hook run does not mutate state).
   procedure Hook_Run_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Ada.Directories.Create_Path (Version.Test_Support.Join (Root, ".git/hooks"));
      Fixture_Programs.Install (Version.Test_Support.Join (Root, ".git/hooks/pre-commit"),
                                Fixture_Programs.Error_Hook);
      Integration_Scenarios.Run (Root, Integration_Scenarios.Hook_Output);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Hook_Run_Matches_Git;

   --  `maintenance run` performs repository maintenance silently (like git),
   --  leaving the repository git-valid; a bad --task errors as git does.
   procedure Maintenance_Run_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Version.Git_Fixtures.Run (Root, "git config user.name T");
      Version.Git_Fixtures.Run (Root, "git config user.email t@e");
      Write_File (Root, "f", "l1" & LF);
      Version.Git_Fixtures.Run (Root, "git add f");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      Write_File (Root, "f", "l1" & LF & "l2" & LF);
      Version.Git_Fixtures.Run (Root, "git add f");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c2");

      Integration_Scenarios.Run (Root, Integration_Scenarios.Maintenance);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Maintenance_Run_Matches_Git;

   --  `interpret-trailers` output must match git byte-for-byte across the
   --  common shapes: appending to an existing trailer block, opening a new
   --  block, --only-trailers extraction, --parse folding, and the empty-value
   --  normalisation ("Fixes: ").
   procedure Interpret_Trailers_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Trailers);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Interpret_Trailers_Matches_Git;

   --  `stripspace` output must match git byte-for-byte for the default cleanup
   --  and the -s/-c modes.
   procedure Stripspace_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Stripspace);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Stripspace_Matches_Git;

   --  `check-ref-format` validity (exit code) and --normalize output must
   --  match git across the refname grammar and the refspec-pattern glob.
   procedure Check_Ref_Format_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Ref_Format);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Check_Ref_Format_Matches_Git;

   --  `mktree` must produce the same tree oid as git for sorted, unsorted, and
   --  mixed blob/subtree input (exercising git tree-order + serialisation).
   procedure Mktree_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Tree_Objects);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mktree_Matches_Git;

   --  `mktag` writes a caller-supplied tag object; its oid must equal git's,
   --  and a type mismatch must be rejected.
   procedure Mktag_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "z", "z" & LF);
      Version.Git_Fixtures.Run (Root, "git add z");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");

      Integration_Scenarios.Run (Root, Integration_Scenarios.Tag_Objects);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Mktag_Matches_Git;

   --  `fmt-merge-msg` must reproduce git's merge-message grouping across the
   --  common FETCH_HEAD shapes: single/local branches, same/different source
   --  grouping, an annotated tag (whose message is appended), and skipping
   --  not-for-merge lines.
   procedure Fmt_Merge_Msg_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f", "a" & LF);
      Version.Git_Fixtures.Run (Root, "git add f");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      Version.Git_Fixtures.Run (Root, "git branch feature");
      Version.Git_Fixtures.Run (Root, "git branch topic");
      Version.Git_Fixtures.Run (Root, "git tag -a v1 -m 'tag one'");

      Integration_Scenarios.Run (Root, Integration_Scenarios.Merge_Message);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Fmt_Merge_Msg_Matches_Git;

   --  version's `archive` now embeds git's pax global header, so both
   --  `get-tar-commit-id` implementations recover the commit id from a
   --  version-produced tar and from a git-produced tar alike.
   procedure Get_Tar_Commit_Id_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f", "a" & LF);
      Version.Git_Fixtures.Run (Root, "git add f");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");

      Integration_Scenarios.Run (Root, Integration_Scenarios.Archive_Id);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Get_Tar_Commit_Id_Matches_Git;

   --  The raw-format diff plumbing (diff-tree/diff-index/diff-files) must
   --  match git across tree/commit, --cached, and unstaged/staged working
   --  changes, including nested paths.
   procedure Diff_Plumbing_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f", "a" & LF);
      Write_File (Root, "g", "x" & LF);
      Ada.Directories.Create_Directory
        (Version.Test_Support.Join (Root, "sub"));
      Write_File (Root, "sub/n", "s" & LF);
      Version.Git_Fixtures.Run (Root, "git add -A");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      Write_File (Root, "f", "a" & LF & "b" & LF);
      Version.Git_Fixtures.Run (Root, "git commit -q -am c2");

      Integration_Scenarios.Run (Root, Integration_Scenarios.Plumbing_Diff);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Diff_Plumbing_Matches_Git;

   --  `replace` manages refs/replace/* and, crucially, object reads honor the
   --  replacement (unless GIT_NO_REPLACE_OBJECTS) -- all matching git.
   procedure Replace_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Integration_Scenarios.Run (Root, Integration_Scenarios.Replace_Blob);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Replace_Matches_Git;

   procedure Plumbing_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "a.txt", "hello" & LF);
      Version.Git_Fixtures.Run (Root, "mkdir -p dir");
      Write_File (Root, "dir/b.txt", "b" & LF);
      Version.Git_Fixtures.Run (Root, "git add a.txt dir/b.txt");
      Version.Write.Save ("first");

      --  Each plumbing command's output must equal git's.
      Version.Git_Fixtures.Compare (Root, CLI, "rev-parse HEAD");
      Version.Git_Fixtures.Compare (Root, CLI, "write-tree");
      Version.Git_Fixtures.Compare (Root, CLI, "ls-files");
      Version.Git_Fixtures.Compare (Root, CLI, "rev-list --count HEAD");
      Version.Git_Fixtures.Compare
        (Root, CLI,
         "hash-object --stdin",
         Project_Tools.Files.Read_Raw_File (Version.Test_Support.Join (Root, "a.txt")));
      Version.Git_Fixtures.Compare (Root, CLI, "symbolic-ref HEAD");
      --  cat-file -e exits 0 for an existing object.
      Version.Git_Fixtures.Run (Root, CLI & " cat-file -e " & Version.Refs.Current_Commit_Id (Version.Repository.Open));
      --  ls-tree one-level (subtree shown as a tree entry) and recursive.
      Version.Git_Fixtures.Compare (Root, CLI, "ls-tree HEAD");
      Version.Git_Fixtures.Compare (Root, CLI, "ls-tree -r HEAD");
      --  for-each-ref (single branch, no tags yet).
      Version.Git_Fixtures.Compare (Root, CLI, "for-each-ref");
      --  for-each-ref richer: add a tag and a second branch, then compare
      --  --format / --sort / glob / --count against git.
      Version.Git_Fixtures.Run (Root, "git tag -a v1 -m release");
      Version.Git_Fixtures.Run (Root, "git branch zzz");
      Version.Git_Fixtures.Compare (Root, CLI, "for-each-ref --format='%(refname:short) %(objecttype)'");
      Version.Git_Fixtures.Compare (Root, CLI, "for-each-ref --sort=-refname --format='%(refname)'");
      Version.Git_Fixtures.Compare (Root, CLI, "for-each-ref 'refs/heads/*'");
      Version.Git_Fixtures.Compare (Root, CLI, "for-each-ref --count=1 --format='%(refname)'");
      --  Bare `branch`/`tag` list; show-ref with/without --tags/--heads;
      --  ls-files -s; rev-list --max-count; cat-file -p <tree> (one level);
      --  describe; for-each-ref --sort=creatordate -- all byte-exact vs git.
      declare
         procedure Oracle (Cmd : String) is
         begin
            Version.Git_Fixtures.Compare (Root, CLI, Cmd);
         end Oracle;
      begin
         Oracle ("branch");
         Oracle ("tag");
         Oracle ("tag -l");
         Oracle ("show-ref");
         Oracle ("show-ref --tags");
         Oracle ("show-ref --heads");
         Oracle ("ls-files -s");
         Oracle ("rev-list --max-count=1 HEAD");
         Oracle ("rev-list -n 1 HEAD");
         Oracle ("cat-file -p HEAD^{tree}");
         Oracle ("describe");
         Oracle ("describe --tags");
         Oracle ("for-each-ref --sort=creatordate");
         Oracle ("rev-parse --short HEAD");
         Oracle ("log --format=%H");
         Oracle ("log --pretty=format:%h");
         Oracle ("log --format='%an|%s'");
         Oracle ("grep hello");
         Oracle ("grep -c hello");
         Oracle ("grep -l hello");
         Oracle ("merge-base HEAD HEAD");
         Oracle ("branch -v");
         Oracle ("branch -a");
         Oracle ("rev-list --all --count");
         Oracle ("tag --sort=-refname");
         Oracle ("tag -l --sort=creatordate");
         Oracle ("log --stat -1");
      end;
      --  cat-file --batch-check and --batch match git (fed the same oid list).
      Version.Git_Fixtures.Compare
        (Root, CLI,
         "cat-file --batch-check",
         Version.Git_Fixtures.Capture (Root, "git rev-parse HEAD HEAD^{tree}"));
      Version.Git_Fixtures.Compare
        (Root, CLI,
         "cat-file --batch",
         Version.Git_Fixtures.Capture (Root, "git rev-parse HEAD:a.txt"));
      --  update-index --chmod flips the exec bit git reads back from the index.
      Version.Git_Fixtures.Run (Root, CLI & " update-index --chmod=+x a.txt");
      Assert
        (Ada.Strings.Fixed.Index (Version.Git_Fixtures.Capture (Root, "git ls-files -s a.txt"), "100755 ") = 1,
         "index mode");
      --  update-index --cacheinfo inserts an entry for an existing blob.
      declare
         Blob : constant String := Commands.Capture (Root, "git hash-object a.txt");
         Id : constant String := Blob (1 .. Blob'Last - 1);
      begin
         Commands.Run (Root, CLI & " update-index --add --cacheinfo 100644," & Id & ",injected");
         Assert (Commands.Capture (Root, "git ls-files -s injected")
                 = "100644 " & Id & " 0" & ASCII.HT & "injected" & LF,
                 "cacheinfo mode and blob");
      end;
      --  update-index --force-remove drops a path from the index.
      Version.Git_Fixtures.Run (Root, CLI & " update-index --force-remove injected");
      Assert (Version.Git_Fixtures.Capture (Root, "git ls-files injected") = "", "index entry removed");
      --  read-tree then write-tree reproduces HEAD's tree id.
      Commands.Run (Root, CLI & " read-tree HEAD");
      Assert (Commands.Capture (Root, CLI & " write-tree")
              = Commands.Capture (Root, "git rev-parse HEAD^{tree}"), "index tree");
      --  symbolic-ref set points HEAD at a ref without touching the worktree.
      Version.Git_Fixtures.Run (Root, "git branch other");
      Version.Git_Fixtures.Run (Root, CLI & " symbolic-ref HEAD refs/heads/other");
      Assert
        (Version.Git_Fixtures.Capture (Root, CLI & " symbolic-ref HEAD") = "refs/heads/other" & LF, "symbolic HEAD");
      Assert
        (Version.Git_Fixtures.Capture (Root, "git symbolic-ref HEAD") = "refs/heads/other" & LF, "symbolic HEAD");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Plumbing_Matches_Git;

   procedure Push_Multiple_And_Glob_Refspecs
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      Remote : constant String :=
        Version.Test_Support.Join (Root, "remote.git");
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "m.txt", "m" & LF);
      Version.Git_Fixtures.Run (Root, "git add m.txt");
      Version.Write.Save ("main-commit");
      Version.Git_Fixtures.Run (Root, "git checkout -q -b feat1");
      Write_File (Root, "f1.txt", "1" & LF);
      Version.Git_Fixtures.Run (Root, "git add f1.txt");
      Version.Write.Save ("feat1-commit");
      Version.Git_Fixtures.Run (Root, "git checkout -q -b feat2");
      Write_File (Root, "f2.txt", "2" & LF);
      Version.Git_Fixtures.Run (Root, "git add f2.txt");
      Version.Write.Save ("feat2-commit");
      Version.Git_Fixtures.Run (Root, "git checkout -q main");

      Version.Git_Fixtures.Run (Root, "git init -q --bare remote.git");
      Version.Git_Fixtures.Run
        (Root, "git remote add origin " & Remote);

      --  Two explicit refspecs in one invocation update both remote refs.
      Version.Git_Fixtures.Run (Root, CLI & " push origin main:refs/heads/main feat1:refs/heads/feat1");
      Assert
        (Version.Git_Fixtures.Capture (Root, "git --git-dir='" & Remote & "' rev-parse refs/heads/main")
         = Version.Git_Fixtures.Capture (Root, "git rev-parse main"), "remote ref main");
      Assert
        (Version.Git_Fixtures.Capture (Root, "git --git-dir='" & Remote & "' rev-parse refs/heads/feat1")
         = Version.Git_Fixtures.Capture (Root, "git rev-parse feat1"), "remote ref feat1");

      --  A wildcard refspec pushes every matching local head (incl. feat2).
      Version.Git_Fixtures.Run (Root, CLI & " push origin 'refs/heads/*:refs/heads/*'");
      Assert
        (Version.Git_Fixtures.Capture (Root, "git --git-dir='" & Remote & "' rev-parse refs/heads/feat2")
         = Version.Git_Fixtures.Capture (Root, "git rev-parse feat2"), "remote ref feat2");
      --  The remote's heads now match the local heads exactly.
      declare
         Options : constant String := "for-each-ref --format='%(refname) %(objectname)' refs/heads/";
      begin
         Assert (Commands.Capture (Root, "git --git-dir='" & Remote & "' " & Options)
                 = Commands.Capture (Root, "git " & Options), "remote heads");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Push_Multiple_And_Glob_Refspecs;

   procedure Credential_Helper_Protocol_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      Helper : constant String := Version.Test_Support.Join (Root, "credential-helper");
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      --  Helper: answers get with fixed credentials, logs store/erase.
      Fixture_Programs.Install (Helper, Fixture_Programs.Credential);
      Version.Git_Fixtures.Run
        (Root, "git config credential.helper " & Helper);

      --  Compare the returned protocol fields, excluding trailing record separators.
      declare
         Input : constant String := "protocol=https" & LF & "host=example.com" & LF;
         function Fields (Program : String) return String is
            Value : constant String := Commands.Capture (Root, Program & " credential fill", Input);
            Last : Natural := Value'Last;
         begin
            while Last > 0 and then Value (Last) = LF loop
               Last := Last - 1;
            end loop;
            return Value (1 .. Last);
         end Fields;
      begin
         Assert (Fields (CLI) = Fields ("git"), "credential fields");
      end;
      declare
         CR    : constant Character := ASCII.CR;
         Input : constant String :=
           "protocol=https" & CR & LF & "host=example.com" & CR & LF & "username=u" & CR & LF & "password=p" & CR & LF;
         function Filled (Program : String) return String is
           (Commands.Capture (Root, Program & " credential fill", Input));
      begin
         Assert (Ada.Strings.Fixed.Index (Filled (CLI), "username=u" & LF) > 0, "credential CR LF lines");
         Assert
           (Ada.Strings.Fixed.Count (Filled (CLI), [1 => CR])
            = Ada.Strings.Fixed.Count (Filled ("git"), [1 => CR]),
            "credential CR LF lines as git reads them");
      end;

      --  approve invokes the helper's store, reject invokes erase.
      Write_File (Root, "log", "");
      Assert
        (Version.Git_Fixtures.Capture
           (Root, CLI & " credential approve",
            "protocol=https" & LF & "host=example.com" & LF
            & "username=alice" & LF & "password=s3cret" & LF) = "", "credential output");
      Assert (Ada.Strings.Fixed.Index (File_Text (Root, "log"), "STORE") > 0, "credential log");
      Write_File (Root, "log", "");
      Assert
        (Version.Git_Fixtures.Capture
           (Root, CLI & " credential reject",
            "protocol=https" & LF & "host=example.com" & LF) = "", "credential output");
      Assert (Ada.Strings.Fixed.Index (File_Text (Root, "log"), "ERASE") > 0, "credential log");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Credential_Helper_Protocol_Matches_Git;

   --  git lfs porcelain: track a pattern, stage an LFS file (caching the media
   --  and pointer), confirm ls-files reports it cached, then round-trip through
   --  the pointer and lfs checkout to restore the media.
   procedure LFS_Porcelain_Round_Trip
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Version.Git_Fixtures.Run (Root, CLI & " lfs track '*.bin'");
      Version.Git_Fixtures.Run (Root, "grep -q 'filter=lfs' .gitattributes");
      Write_File (Root, "big.bin", "porcelain media" & LF);
      Version.Git_Fixtures.Run (Root, CLI & " stage .gitattributes big.bin");
      --  ls-files reports the staged pointer with the cached marker '*'.
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, CLI & " lfs ls-files"), "* big.bin") > 0,
         "unexpected output for lfs ls-files");
      --  Replace the working file with its pointer, then restore via checkout.
      Project_Tools.Files.Write_Raw_File
        (Version.Test_Support.Join (Root, "big.bin"),
         Version.Git_Fixtures.Capture (Root, CLI & " lfs pointer --file=big.bin"));
      Version.Git_Fixtures.Run (Root, "grep -q 'git-lfs' big.bin");
      Version.Git_Fixtures.Run (Root, CLI & " lfs checkout big.bin");
      Assert (File_Text (Root, "big.bin") = "porcelain media", "media checkout");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end LFS_Porcelain_Round_Trip;

   --  git lfs maintenance/history: migrate a plain blob into LFS (rewriting
   --  history), confirm ls-files/fsck see it, then prune (keeping the still-
   --  referenced object) and export it back out.
   procedure LFS_Migrate_And_Maintenance
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);

      Write_File (Root, "data.bin", "plain media payload" & LF);
      Version.Git_Fixtures.Run (Root, "git add data.bin");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      --  Before migrate the blob is plain content, not a pointer.
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, "git cat-file -p HEAD:data.bin"), "git-lfs") = 0,
         "unexpected output for git cat-file -p HEAD:data.bin");

      Version.Git_Fixtures.Run (Root, CLI & " lfs migrate import --include='*.bin'");
      --  After import the committed blob is an LFS pointer and .gitattributes
      --  carries the rule.
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, "git cat-file -p HEAD:data.bin"), "git-lfs") > 0,
         "unexpected output for git cat-file -p HEAD:data.bin");
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, "git cat-file -p HEAD:.gitattributes"), "filter=lfs") > 0,
         "unexpected output for git cat-file -p HEAD:.gitattributes");
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, CLI & " lfs ls-files"), "data.bin") > 0,
         "unexpected output for lfs ls-files");
      Assert (Version.Git_Fixtures.Capture (Root, CLI & " lfs fsck") = "Git LFS fsck OK" & LF, "LFS integrity");
      --  The migrated object is referenced by HEAD, so prune retains it.
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, CLI & " lfs prune"), "1 retained") > 0,
         "unexpected output for lfs prune");

      Version.Git_Fixtures.Run (Root, CLI & " lfs migrate export --include='*.bin'");
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, "git cat-file -p HEAD:data.bin"), "git-lfs") = 0,
         "unexpected output for git cat-file -p HEAD:data.bin");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end LFS_Migrate_And_Maintenance;

   --  archive tar filter: a configured tar.<fmt>.command pipes the tar output
   --  through the command (git's mechanism), and an unconfigured format errors.
   procedure Archive_Tar_Filter_Command
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "a.txt", "hello" & LF);
      Version.Git_Fixtures.Run (Root, "git add a.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");

      --  Identity filter (cat) exercises the pipe mechanism deterministically.
      Version.Git_Fixtures.Run (Root, "git config tar.tar.cpy.command cat");
      Version.Git_Fixtures.Run (Root, CLI & " archive HEAD --format tar.cpy --output out.tar.cpy");
      --  cat passes the tar through unchanged, so it lists the archived file.
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture (Root, "tar -tf out.tar.cpy"), "a.txt") > 0,
         "unexpected output for tar -tf out.tar.cpy");

      --  A format with no configured filter is rejected (git parity).
      Version.Git_Fixtures.Run (Root, CLI & " archive HEAD --format tar.nofilter --output x", Expect_Failure => True);

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Archive_Tar_Filter_Command;

   --  A byte difference the log prints identically is no report at all: a
   --  carriage return is invisible (and a runner trims it at end of line),
   --  and so is a trailing space. Render both, for assert messages only --
   --  the comparisons stay on the raw bytes.
   function Visible (Text : String) return String;

   function Visible (Text : String) return String is
      Result : Ada.Strings.Unbounded.Unbounded_String;
   begin
      for I in Text'Range loop
         if Text (I) = Character'Val (13) then
            Ada.Strings.Unbounded.Append (Result, "<CR>");
         elsif Text (I) = ' '
           and then I < Text'Last
           and then Text (I + 1) = Character'Val (10)
         then
            Ada.Strings.Unbounded.Append (Result, "<SP>");
         else
            Ada.Strings.Unbounded.Append (Result, Text (I));
         end if;
      end loop;

      return Ada.Strings.Unbounded.To_String (Result);
   end Visible;

   function Read_Raw_Bytes (Path : String) return String is
      use Ada.Streams.Stream_IO;
      File   : File_Type;
      Result : Ada.Strings.Unbounded.Unbounded_String;
      Buffer : Ada.Streams.Stream_Element_Array (1 .. 4096);
      Last   : Ada.Streams.Stream_Element_Offset;
   begin
      Open (File, In_File, Path);
      while not End_Of_File (File) loop
         Read (File, Buffer, Last);
         for I in Buffer'First .. Last loop
            Ada.Strings.Unbounded.Append
              (Result, Character'Val (Integer (Buffer (I))));
         end loop;
      end loop;
      Close (File);
      return Ada.Strings.Unbounded.To_String (Result);
   end Read_Raw_Bytes;

   procedure Output_Is_Byte_Exact_Against_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      LF : constant Character := Character'Val (10);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      --  A blob without a trailing newline, so cat-file byte-exactness is
      --  observable; an untracked file drives a single porcelain line.
      Write_File (Root, "nn.txt", "no-newline");
      Version.Git_Fixtures.Run (Root, "git add nn.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      Write_File (Root, "u.txt", "x" & LF);

      Assert
        (Version.Git_Fixtures.Capture
           (Root, CLI & " status --porcelain") = "?? u.txt" & LF,
         "status --porcelain must not append a spurious trailing newline");

      Assert
        (Version.Git_Fixtures.Capture
           (Root, CLI & " cat-file -p HEAD:nn.txt") = "no-newline",
         "cat-file must emit blob bytes without a forced trailing newline");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Output_Is_Byte_Exact_Against_Git;

   procedure Rerere_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Rerere, Reference => True);
      V : constant String := Run (Base, Rerere, Reference => False);
   begin
      Assert (G = V,
              "rerere status/remaining/clear must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Rerere_Matches_Git;

   --  A real conflicted merge, end to end, against git: the conflicted file's
   --  bytes (all three conflict styles), the unmerged index stages, the
   --  rr-cache conflict id and its preimage, plus -Xours (which resolves the
   --  conflicting hunk only -- the other side's clean hunk must survive).
   --  Commit dates are pinned so both repositories produce identical commit
   --  ids, which makes the diff3 base label (an abbreviated oid) comparable.
   procedure Merge_Conflict_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Merge_Conflict, Reference => True);
      V : constant String := Run (Base, Merge_Conflict, Reference => False);
   begin
      Assert (G = V,
              "conflicted merge must match git byte for byte." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Merge_Conflict_Matches_Git;

   --  A rename on one side makes git disambiguate the conflict markers with
   --  each side's own path (`HEAD:old.txt` / `feature:new.txt`); renames to the
   --  same path keep the plain labels.  Also covers -Xignore-space-change,
   --  where a side whose only change is whitespace loses to the other side.
   procedure Merge_Rename_And_Whitespace_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Rename_Merge, Reference => True);
      V : constant String := Run (Base, Rename_Merge, Reference => False);
   begin
      Assert (G = V,
              "rename labels and whitespace merges must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Merge_Rename_And_Whitespace_Matches_Git;

   --  The merge classes that had gone unprobed: the "Auto-merging" line on a
   --  cleanly content-merged path (and its ordering against a CONFLICT line),
   --  a custom merge driver that exits non-zero (its output is the result),
   --  and merge.renormalize (line-ending churn is not a change).
   procedure Merge_Untested_Classes_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Merge_Classes, Reference => True);
      V : constant String := Run (Base, Merge_Classes, Reference => False);
   begin
      Assert (G = V,
              "auto-merging / merge driver / renormalize must match git."
              & LF & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Merge_Untested_Classes_Match_Git;

   --  status/blame classes that had never been compared with git: a mode-only
   --  change (chmod +x), an entirely-untracked directory (git collapses it to
   --  `dir/`; -uall lists it out), and blame's line attribution.
   procedure Status_And_Blame_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Status_Blame, Reference => True);
      V : constant String := Run (Base, Status_Blame, Reference => False);
   begin
      Assert (G = V,
              "status (mode change, untracked dirs) and blame must match"
              & " git." & LF & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Status_And_Blame_Match_Git;

   --  The diff engine is git's own (indent heuristic included), so hunks land
   --  where git puts them; `log -p`, `show <rev>:<path>`, `-U<n>` and
   --  `rev-parse --show-toplevel` are exercised alongside it.
   procedure Diff_Engine_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Diff_Engine, Reference => True);
      V : constant String := Run (Base, Diff_Engine, Reference => False);
   begin
      Assert (G = V,
              "diff hunks / log -p / show rev:path must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Diff_Engine_Matches_Git;

   procedure Run_Parity_Transcript
     (Root : String; Test : Option_Comparisons.Scenario; Context : String)
   is
      G : constant String := Option_Comparisons.Run (Root, Test, Reference => True);
      V : constant String := Option_Comparisons.Run (Root, Test, Reference => False);
   begin
      Assert (G = V,
              Context & " transcript must match git byte-for-byte." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Run_Parity_Transcript;

   --  `commit`: git's option surface and the state machines behind it --
   --  bundled flags, -m paragraphs, amend keeping the author, reuse, fixup
   --  and squash subjects, sign-off and trailers, dates, partial commits,
   --  nothing-to-commit, the editor template, merge and cherry-pick
   --  conclusion, and the unmerged refusal.
   procedure Commit_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Commit_Options, "commit");
   end Commit_Option_Surface_Matches_Git;

   --  `checkout`/`switch`: branch creation and reset, orphans, detaching,
   --  the remote-name DWIM and tracking, carried and refused local edits
   --  (staged ones keeping their index state), path restores with git's
   --  "Updated N paths" line, and switch's stricter operand rules.
   procedure Checkout_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Checkout_Options, "checkout");
   end Checkout_Option_Surface_Matches_Git;

   --  `add`: git's option surface -- reporting under -n/-v, -A/-u and
   --  their conflicts, deletions with and without --ignore-removal, the
   --  ignored-path refusal, unmatched pathspecs, --chmod, -N (an
   --  intent-to-add entry that status reports as unstaged and a commit
   --  leaves out), --renormalize and --pathspec-from-file.
   procedure Add_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Add_Options, "add");
   end Add_Option_Surface_Matches_Git;

   --  `rebase`: git's option surface -- -q/-v/--stat, --onto/--keep-base/
   --  --fork-point, the up-to-date short-cut and -f/--no-ff, --exec (with
   --  a failing command), --autosquash, --signoff and the date flags, -X
   --  strategy options resolving a conflict, --update-refs, the
   --  cherry-pick dedup warning and --reapply-cherry-picks with --empty,
   --  a flattened merge, the conflict stop with --abort/--skip/--continue,
   --  and an interactive edit stop.
   procedure Rebase_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Rebase_Options, "rebase");
   end Rebase_Option_Surface_Matches_Git;

   --  `diff`: git's option surface -- the whitespace family, -I and
   --  --ignore-blank-lines (with git's one-byte-line quirk), -W and
   --  --inter-hunk-context, -R, --check, --color with --ws-error-highlight,
   --  the algorithms, --relative, -O, --full-index, --merge-base, textconv,
   --  intent-to-add entries, --output and the --submodule formats.
   procedure Diff_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Diff_Options, "diff");
   end Diff_Option_Surface_Matches_Git;

   --  `log` (and `show`): git's option surface -- dates (approxidate),
   --  the walk selectors (--author-date-order, --min/max-parents,
   --  --ancestry-path, --full-history/--sparse, --simplify-by-decoration,
   --  ref globs and excludes, --stdin, --bisect, -g, --merge), the header
   --  layouts (mailmap, tabs, --abbrev-commit, --log-size, -z, decorations
   --  and their filters, --source, --left-right marks, --boundary,
   --  --parents/--children, notes refs, --show-linear-break, --line-prefix,
   --  --output), the pretty aliases and formats, --date modes, -m and
   --  --diff-merges, and the diff-family passthrough.
   procedure Log_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Log_Options, "log");
   end Log_Option_Surface_Matches_Git;

   --  `show`: git's option surface as log's no-walk form -- merges as
   --  dense combined diffs (-c/--cc, the ported combine-diff), -m and
   --  --first-parent, the summary formats against the first parent, tags,
   --  trees and blobs in turn, `rev:path`, ranges and -n turning the walk
   --  back on, ref seeding, the walk filters, marks and decorations, the
   --  pretty forms and dates, and the diff-family passthrough; plus
   --  `log -c/--cc` and `diff-tree -c/--cc`.
   procedure Show_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Show_Options, "show");
   end Show_Option_Surface_Matches_Git;

   --  `blame`: git's option surface over the blame.c port -- the operand
   --  DWIM, every layout switch, -L in all its forms, ranges and boundaries,
   --  --reverse, --first-parent, -M/-C, --ignore-rev with its marks,
   --  mailmap, the blame.*/color.blame.* config, dates, --contents, and
   --  the error texts.  Nothing here is attributed to the working tree, so
   --  no "Not Committed Yet" timestamp can drift between the two runs.
   procedure Blame_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Blame_Options, "blame");
   end Blame_Option_Surface_Matches_Git;

   --  `describe`: git's option surface over the describe.c port -- exact
   --  and searched names, --tags/--all, --long/--abbrev, --candidates and
   --  --exact-match, --first-parent, --match/--exclude, misnamed tags,
   --  --always, --debug, blobs, --contains, --dirty/--broken, the error
   --  texts, and a merge-heavy DAG with a dozen tags for the search itself.
   procedure Describe_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Describe_Options, "describe");
   end Describe_Option_Surface_Matches_Git;

   --  `shortlog`: git's option surface over the shortlog.c port -- the
   --  groupings (-c, --group=author|committer|trailer:|format:), -s/-n/-e,
   --  -w wrapping, --format records, the subject rules ([PATCH], folding,
   --  <none>), .mailmap, the walk options, and the log-on-stdin form.
   procedure Shortlog_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Shortlog_Options, "shortlog");
   end Shortlog_Option_Surface_Matches_Git;

   --  `grep`: git's option surface over the grep.c port -- the pattern
   --  expression, every output layout, context and function context,
   --  binary handling, quoting, pathspecs and depth, revisions and blobs,
   --  --cached/--untracked/--no-index, config, the error texts, and the
   --  edge cases of context merging, -w, -o and --column.
   procedure Grep_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Grep_Options, "grep");
   end Grep_Option_Surface_Matches_Git;

   --  `notes`: git's option surface and state machines -- the message
   --  pieces (-m/-F/-C/-c, separators, stripspace), the editor template
   --  (add/edit/append, the empty-message removal), --ref and the
   --  GIT_NOTES_REF/core.notesRef defaults, copy (including --stdin and
   --  --for-rewrite with notes.rewrite* config), remove --stdin, prune
   --  -n/-v, and merge with every strategy plus the manual worktree,
   --  --commit and --abort flow.
   procedure Notes_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Notes_Options, "notes");
   end Notes_Option_Surface_Matches_Git;

   --  `tag`: git's option surface -- creation (lightweight on any object,
   --  -a/-m/-F/-e/--trailer/--cleanup, -f with git's report, the editor
   --  template, nested-tag advice, --create-reflog), listing (patterns,
   --  -n, --format, --sort keys, -i, --contains/--no-contains/--merged/
   --  --no-merged/--points-at with their defaults, --column, --omit-empty,
   --  --color, tag.sort and column.* config), delete and verify, and git's
   --  refusals.
   procedure Tag_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Tag_Options, "tag");
   end Tag_Option_Surface_Matches_Git;

   --  `branch`: git's option surface -- the listing formats (plain, -v,
   --  -vv with upstream and worktree marks, -a/-r, patterns, -i, --sort,
   --  --format, --column, --color, the detached-HEAD line, the filters
   --  with their HEAD defaults), creation with tracking (--track modes,
   --  branch.autoSetupMerge/Rebase, --create-reflog, the reflog entries),
   --  --set-upstream-to/--unset-upstream, -m/-M/-c/-C with reflog and
   --  config carried along, -d/-D with git's merged checks and messages,
   --  --edit-description, --show-current, and git's refusals.
   procedure Branch_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Branch_Options, "branch");
   end Branch_Option_Surface_Matches_Git;

   --  `stash`: git's option surface -- push/save with -u/-a/-k/-S/-m,
   --  pathspecs and --pathspec-from-file, list through the log machinery,
   --  show with -u/--only-untracked and the diff options, apply/pop with
   --  --index, -q and the conflict-marker labels (including the merge onto
   --  a dirty tree, its narration and the status git prints afterwards),
   --  drop, branch, create, store and clear, with git's messages.
   procedure Stash_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Stash_Options, "stash");
   end Stash_Option_Surface_Matches_Git;

   procedure Worktree_Option_Surface_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Worktree_Options, "worktree");
   end Worktree_Option_Surface_Matches_Git;

   procedure Worktree_Repair_And_Unborn_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
   begin
      Run_Parity_Transcript (Root, Option_Comparisons.Repair_Options, "worktree repair");
   end Worktree_Repair_And_Unborn_Match_Git;

   procedure Bisect_Run_And_Patch_Id_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Bisect_Run, Reference => True);
      V : constant String := Run (Base, Bisect_Run, Reference => False);
   begin
      Assert (G = V,
              "bisect run and patch-id must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Bisect_Run_And_Patch_Id_Match_Git;

   --  `subtree add` grafts a foreign history in as a merge; `subtree split`
   --  lifts the prefix back out as a standalone lineage, reusing the foreign
   --  commits and copying the rest with their identities intact.  Both the
   --  resulting commit ids and the printed output must be git's.
   procedure Subtree_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Subtree, Reference => True);
      V : constant String := Run (Base, Subtree, Reference => False);
   begin
      Assert (G = V,
              "subtree add/split must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Subtree_Matches_Git;

   --  `ls-remote`, `check-attr` (macros, negation, precedence, `-a` ordering),
   --  `check-mailmap` and `for-each-repo`.
   procedure Plumbing_Queries_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Queries, Reference => True);
      V : constant String := Run (Base, Queries, Reference => False);
   begin
      Assert (G = V,
              "ls-remote/check-attr/check-mailmap/for-each-repo must match "
              & "git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Plumbing_Queries_Match_Git;

   --  `merge-tree --write-tree`: the merged tree (conflicted paths carrying the
   --  marked-up blob), the stage 1/2/3 entries, the messages, and the exit
   --  code -- plus `show-index`, `unpack-file` and `prune-packed`.
   procedure Merge_Tree_And_Pack_Plumbing_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Merge_Tree, Reference => True);
      V : constant String := Run (Base, Merge_Tree, Reference => False);
   begin
      Assert (G = V,
              "merge-tree and the pack plumbing must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Merge_Tree_And_Pack_Plumbing_Match_Git;

   --  The merge plumbing: `merge-index` driving `merge-one-file` (clean and
   --  conflicted), and the strategy backends.  The conflict-marker labels are
   --  the temporary files' names, which git randomizes, so they are folded
   --  away before comparing.
   procedure Merge_Plumbing_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Merge_Index, Reference => True);
      V : constant String := Run (Base, Merge_Index, Reference => False);
   begin
      Assert (G = V,
              "the merge plumbing must match git." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Merge_Plumbing_Matches_Git;

   --  `commit-graph write` (byte-identical, including the EDGE chunk an
   --  octopus merge needs), `filter-branch` over its four filters, and a
   --  `fast-export`/`fast-import` round-trip through git.
   procedure History_Tools_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, History, Reference => True);
      V : constant String := Run (Base, History, Reference => False);
   begin
      Assert (G = V,
              "commit-graph, fast-export and filter-branch must match git."
              & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end History_Tools_Match_Git;

   procedure Merge_File_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Merge_File, Reference => True);
      V : constant String := Run (Base, Merge_File, Reference => False);
   begin
      Assert (G = V,
              "merge-file must match git byte-for-byte." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Merge_File_Matches_Git;

   procedure Merge_Output_Matches_Git_Stat
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);

      procedure Assert_In (Hay, Needle, Ctx : String) is
      begin
         Assert (Ada.Strings.Fixed.Index (Hay, Needle) /= 0,
                 Ctx & " (missing """ & Needle & """)");
      end Assert_In;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "f.txt", "a" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      Version.Git_Fixtures.Run (Root, "git checkout -q -b feat");
      Write_File (Root, "g.txt", "x" & LF);
      Version.Git_Fixtures.Run (Root, "git add g.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c2");
      Version.Git_Fixtures.Run (Root, "git checkout -q -");

      --  Fast-forward: Updating <o>..<n> / Fast-forward / stat / create mode.
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Root, "env LC_ALL=C " & CLI & " merge feat",
              Merge => True);
      begin
         Assert_In (Out_Text, "Updating ", "ff updating line");
         Assert_In (Out_Text, "Fast-forward", "ff headline");
         Assert_In (Out_Text, " g.txt | 1 +", "ff stat line");
         Assert_In (Out_Text, " 1 file changed, 1 insertion(+)", "ff footer");
         Assert_In (Out_Text, " create mode 100644 g.txt", "ff summary");
      end;

      --  Diverge, then a real merge commit: "Merge made by ..." + stat.
      Version.Git_Fixtures.Run (Root, "git checkout -q -b other HEAD~1");
      Write_File (Root, "h.txt", "y" & LF);
      Version.Git_Fixtures.Run (Root, "git add h.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c3");
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Root, "env LC_ALL=C " & CLI & " merge -m m feat",
              Merge => True);
      begin
         Assert_In (Out_Text, "Merge made by the 'ort' strategy.", "mc headline");
         Assert_In (Out_Text, " g.txt | 1 +", "mc stat line");
         Assert_In (Out_Text, " 1 file changed, 1 insertion(+)", "mc footer");
         Assert_In (Out_Text, " create mode 100644 g.txt", "mc summary");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Merge_Output_Matches_Git_Stat;

   procedure Bisect_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Bisect, Reference => True);
      V : constant String := Run (Base, Bisect, Reference => False);
   begin
      Assert (G = V,
              "bisect transcript must match git byte-for-byte." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Bisect_Matches_Git;

   procedure Show_Branch_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      use Native_Comparisons;
      G : constant String := Run (Base, Show_Branch, Reference => True);
      V : constant String := Run (Base, Show_Branch, Reference => False);
   begin
      Assert (G = V,
              "show-branch must match git byte-for-byte." & LF
              & "--- git ---" & LF & Visible (G)
              & LF & "--- version ---" & LF & Visible (V));
   end Show_Branch_Matches_Git;

   procedure Fetch_Summary_Matches_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI     : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      Up      : constant String := Version.Test_Support.Join (Base, "up.git");
      Work    : constant String := Version.Test_Support.Join (Base, "work");
      Clone   : constant String := Version.Test_Support.Join (Base, "clone");

      procedure Assert_In (Hay, Needle, Ctx : String) is
      begin
         Assert (Ada.Strings.Fixed.Index (Hay, Needle) /= 0,
                 Ctx & " (missing """ & Needle & """)");
      end Assert_In;
   begin
      --  Create the bare upstream with an explicit default branch so the test
      --  is hermetic (does not depend on the ambient init.defaultBranch) and
      --  the pushed `main` matches the remote HEAD.
      Version.Git_Fixtures.Run (Old_Dir, "git init -q --bare -b main " & Up);
      Version.Init.Init (Work);
      Configure_User (Work);
      Write_File (Work, "f.txt", "a" & LF);
      Version.Git_Fixtures.Run (Work, "git add f.txt");
      Version.Git_Fixtures.Run (Work, "git commit -q -m c1");
      Version.Git_Fixtures.Run (Work, "git branch -M main");
      Version.Git_Fixtures.Run (Work, "git remote add origin " & Up);
      Version.Git_Fixtures.Run (Work, "git push -q -u origin main");

      Version.Git_Fixtures.Run (Old_Dir, CLI & " clone " & Up & " " & Clone);
      --  Advance upstream so the clone has one branch update to report.
      Write_File (Work, "g.txt", "x" & LF);
      Version.Git_Fixtures.Run (Work, "git add g.txt");
      Version.Git_Fixtures.Run (Work, "git commit -q -m c2");
      Version.Git_Fixtures.Run (Work, "git push -q origin main");

      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Clone, "env LC_ALL=C " & CLI & " fetch origin",
              Merge => True);
      begin
         Assert_In (Out_Text, "From ", "fetch From line");
         Assert_In (Out_Text, "  main       -> origin/main", "fetch update line");
      end;

      --  Clone records refs/remotes/origin/HEAD (git parity, drives ordering).
      Assert
        (Ada.Strings.Fixed.Index
           (Read_Raw_Bytes
              (Version.Test_Support.Join
                 (Clone, ".git/refs/remotes/origin/HEAD")),
            "ref: refs/remotes/origin/main") /= 0,
         "clone writes origin/HEAD symref");

      --  A trailing-slash for-each-ref pattern lists refs (not an error), even
      --  with the origin/HEAD symref present.
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Clone, CLI & " for-each-ref --format='%(refname)' refs/remotes/",
              Merge => True);
      begin
         Assert_In (Out_Text, "refs/remotes/origin/main", "for-each-ref match");
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, "error:") = 0,
            "for-each-ref trailing-slash pattern must not error");
      end;

      --  Explicit `pull <remote> <branch>` reports git's FETCH_HEAD form.
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Clone, "env LC_ALL=C " & CLI & " pull origin main",
              Merge => True);
      begin
         Assert_In (Out_Text, " * branch", "pull explicit FETCH_HEAD kind");
         Assert_In (Out_Text, "-> FETCH_HEAD", "pull explicit FETCH_HEAD target");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Fetch_Summary_Matches_Git;

   procedure Merge_Conflict_Diagnostics_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);

      procedure Assert_In (Hay, Needle, Ctx : String) is
      begin
         Assert (Ada.Strings.Fixed.Index (Hay, Needle) /= 0,
                 Ctx & " (missing """ & Needle & """)");
      end Assert_In;
      procedure Assert_Out (Hay, Needle, Ctx : String) is
      begin
         Assert (Ada.Strings.Fixed.Index (Hay, Needle) = 0,
                 Ctx & " (unexpected """ & Needle & """)");
      end Assert_Out;
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      --  modify/delete: git prints no "Auto-merging" (no content merge).
      Write_File (Root, "f.txt", "a" & LF & "b" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      Version.Git_Fixtures.Run (Root, "git checkout -q -b feat");
      Version.Git_Fixtures.Run (Root, "git rm -q f.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m del");
      Version.Git_Fixtures.Run (Root, "git checkout -q -");
      Write_File (Root, "f.txt", "a" & LF & "M" & LF);
      Version.Git_Fixtures.Run (Root, "git add f.txt");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c3");
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Root, "env LC_ALL=C " & CLI & " merge feat",
              Merge => True, Expect_Failure => True);
      begin
         Assert_In
           (Out_Text, "CONFLICT (modify/delete): f.txt deleted in feat",
            "modify/delete conflict line");
         Assert_Out (Out_Text, "Auto-merging", "modify/delete has no Auto-merging");
      end;

      --  file/directory: git renames the losing file to <path>~<branch>.
      declare
         DF : constant String := Version.Test_Support.Join (Root, "df");
      begin
         Version.Init.Init (DF);
         Configure_User (DF);
         Write_File (DF, "base.txt", "x" & LF);
         Version.Git_Fixtures.Run (DF, "git add .");
         Version.Git_Fixtures.Run (DF, "git commit -q -m c1");
         Version.Git_Fixtures.Run (DF, "git checkout -q -b feat");
         Write_File (DF, "thing", "FILE" & LF);
         Version.Git_Fixtures.Run (DF, "git add thing");
         Version.Git_Fixtures.Run (DF, "git commit -q -m c2");
         Version.Git_Fixtures.Run (DF, "git checkout -q -");
         Version.Git_Fixtures.Run (DF, "mkdir -p thing");
         Write_File (DF, "thing/inner.txt", "DIR" & LF);
         Version.Git_Fixtures.Run (DF, "git add thing/inner.txt");
         Version.Git_Fixtures.Run (DF, "git commit -q -m c3");
         declare
            Out_Text : constant String :=
              Version.Git_Fixtures.Capture
                (DF, "env LC_ALL=C " & CLI & " merge feat",
                 Merge => True, Expect_Failure => True);
         begin
            Assert_In
              (Out_Text,
               "CONFLICT (file/directory): directory in the way of thing "
               & "from feat; moving it to thing~feat instead.",
               "file/directory conflict message");
         end;
         Assert
           (Ada.Directories.Exists (Version.Test_Support.Join (DF, "thing~feat")),
            "file/directory moves the losing file to thing~feat");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Merge_Conflict_Diagnostics_Match_Git;

   procedure Cone_Sparse_Index_Is_Operable
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "root.txt", "r" & LF);
      Version.Git_Fixtures.Run (Root, "mkdir -p keep drop");
      Write_File (Root, "keep/a.txt", "a" & LF);
      Write_File (Root, "drop/x.txt", "x" & LF);
      Version.Git_Fixtures.Run (Root, "git add -A");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");
      --  Put git into cone-mode sparse checkout with a sparse (v3) index.
      Version.Git_Fixtures.Run (Root, "git sparse-checkout init --cone");
      Version.Git_Fixtures.Run (Root, "git config index.sparse true");
      Version.Git_Fixtures.Run (Root, "git sparse-checkout set keep");

      --  version must operate on git's v3 sparse index (not error), and treat
      --  the sparse-excluded drop/ as absent-by-design (clean, not deleted).
      Assert
        (Version.Git_Fixtures.Capture
           (Root, "env LC_ALL=C " & CLI & " status --porcelain",
             Merge => True) = "",
         "cone sparse status is clean (drop/ not reported deleted)");

      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Root, "env LC_ALL=C " & CLI & " ls-files",
              Merge => True);
      begin
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, "keep/a.txt") /= 0
            and then Ada.Strings.Fixed.Index (Out_Text, "drop/x.txt") /= 0
            and then Ada.Strings.Fixed.Index (Out_Text, "error") = 0,
            "cone sparse ls-files reads the v3 index");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Cone_Sparse_Index_Is_Operable;

   procedure Sparse_Checkout_Set_Round_Trips_With_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Root    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI     : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
   begin
      Version.Init.Init (Root);
      Configure_User (Root);
      Ada.Directories.Set_Directory (Root);
      Write_File (Root, "top.txt", "t" & LF);
      Version.Git_Fixtures.Run (Root, "mkdir -p src docs");
      Write_File (Root, "src/s.txt", "s" & LF);
      Write_File (Root, "docs/d.txt", "d" & LF);
      Version.Git_Fixtures.Run (Root, "git add -A");
      Version.Git_Fixtures.Run (Root, "git commit -q -m c1");

      --  version sets a cone-mode sparse checkout ...
      Version.Git_Fixtures.Run (Root, "env LC_ALL=C " & CLI & " sparse-checkout set src");

      --  ... whose pattern file matches git byte-for-byte ...
      Assert
        (Read_Raw_Bytes (Version.Test_Support.Join (Root, ".git/info/sparse-checkout"))
           = "/*" & LF & "!/*/" & LF & "/src/" & LF,
         "version writes git's cone patterns");

      --  ... and real git reads it: the excluded path is skip-worktree (not
      --  deleted), so status is clean and ls-files -t marks it 'S'.
      Assert
        (Version.Git_Fixtures.Capture
           (Root, "env LC_ALL=C " & "git status --porcelain",
             Merge => True) = "",
         "git sees a version-made sparse checkout as clean");

      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Root, "env LC_ALL=C " & "git ls-files -t",
              Merge => True);
      begin
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, "S docs/d.txt") /= 0,
            "git marks the excluded path skip-worktree");
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, "H src/s.txt") /= 0,
            "git marks the included path present");
      end;

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Sparse_Checkout_Set_Round_Trips_With_Git;

   procedure Submodule_Foreach_Sync_Deinit_Match_Git
     (T : in out AUnit.Test_Cases.Test_Case'Class)
   is
      Base    : constant String :=
        Version.Temp_Fixture.Root (Version.Temp_Fixture.Test_Case (T));
      Old_Dir : constant String := Ada.Directories.Current_Directory;
      CLI     : constant String :=
        Version.Test_Support.CLI_Command (Old_Dir);
      Super   : constant String := Version.Test_Support.Join (Base, "super");
   begin
      --  A submodule upstream and a superproject that embeds it (set up with
      --  real git; version's foreach/sync/deinit then operate on it).
      Commands.Run (Base, "git init -q dep.up");
      Commands.Run (Base & "/dep.up", "git config user.email a@b.c");
      Commands.Run (Base & "/dep.up", "git config user.name t");
      Write_File (Base, "dep.up/f", "d" & LF);
      Commands.Run (Base & "/dep.up", "git add f");
      Commands.Run (Base & "/dep.up", "git commit -q -m dep");
      Commands.Run (Base, "git init -q super");
      Commands.Run (Base & "/super", "git config user.email a@b.c");
      Commands.Run (Base & "/super", "git config user.name t");
      Write_File (Base, "super/top.txt", "top" & LF);
      Commands.Run (Base & "/super", "git add top.txt");
      Commands.Run
        (Base & "/super", "git -c protocol.file.allow=always submodule add -q 'file://" & Base & "/dep.up' vendor/dep");
      Commands.Run (Base & "/super", "git commit -q -m add");

      Fixture_Programs.Install (Super & "/.git/report", Fixture_Programs.Submodule_Path);
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Super, "env LC_ALL=C " & CLI & " submodule foreach ../../.git/report",
              Merge => True);
      begin
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, "Entering 'vendor/dep'") /= 0
            and then Ada.Strings.Fixed.Index (Out_Text, "P=vendor/dep") /= 0,
            "submodule foreach runs the command with $sm_path in each submodule");
      end;

      --  sync copies the .gitmodules URL into .git/config.
      Assert
        (Ada.Strings.Fixed.Index
           (Version.Git_Fixtures.Capture
              (Super, "env LC_ALL=C " & CLI & " submodule sync",
               Merge => True),
            "Synchronizing submodule url for 'vendor/dep'") /= 0,
         "submodule sync reports each synchronized submodule");
      Assert (Version.Git_Fixtures.Capture (Super, "git config submodule.vendor/dep.url") /= "", "submodule URL");

      --  deinit empties the worktree and drops the config, keeping .gitmodules.
      declare
         Out_Text : constant String :=
           Version.Git_Fixtures.Capture
             (Super, "env LC_ALL=C " & CLI & " submodule deinit vendor/dep",
              Merge => True);
      begin
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, "Cleared directory 'vendor/dep'")
            /= 0
            and then Ada.Strings.Fixed.Index
                       (Out_Text, "unregistered for path 'vendor/dep'") /= 0,
            "submodule deinit clears the directory and unregisters the path");
      end;
      Assert (Version.Git_Fixtures.Capture (Super, "ls -A vendor/dep") = "", "empty submodule directory");
      Version.Git_Fixtures.Run (Super, "git config submodule.vendor/dep.url", Expect_Failure => True);
      Version.Git_Fixtures.Run (Super, "grep -q vendor/dep .gitmodules");

      Ada.Directories.Set_Directory (Old_Dir);
   exception
      when others =>
         Ada.Directories.Set_Directory (Old_Dir);
         raise;
   end Submodule_Foreach_Sync_Deinit_Match_Git;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Submodule_Foreach_Sync_Deinit_Match_Git'Access,
         "Submodule: foreach/sync/deinit match git");
      Register_Routine
        (T, Sparse_Checkout_Set_Round_Trips_With_Git'Access,
         "Sparse: version sparse-checkout set round-trips with git");
      Register_Routine
        (T, Archive_Tar_Filter_Command'Access,
         "Archive: configured tar.<fmt>.command filters, unknown format errors");
      Register_Routine
        (T, Cone_Sparse_Index_Is_Operable'Access,
         "Sparse: version operates on git cone-mode sparse (v3) index");
      Register_Routine
        (T, Merge_Conflict_Diagnostics_Match_Git'Access,
         "Merge: modify/delete conflict has no spurious Auto-merging");
      Register_Routine
        (T, Fetch_Summary_Matches_Git'Access,
         "Fetch: prints git's From/<old>..<new> -> origin/<branch> summary");
      Register_Routine
        (T, Merge_Output_Matches_Git_Stat'Access,
         "Merge: fast-forward/merge-commit emit git's Updating + --stat/summary");
      Register_Routine
        (T, Output_Is_Byte_Exact_Against_Git'Access,
         "Output: status/cat-file emit git-exact bytes (no spurious newline)");
      Register_Routine
        (T, LFS_Porcelain_Round_Trip'Access,
         "LFS porcelain: track/stage/ls-files/pointer/checkout round-trip");
      Register_Routine
        (T, LFS_Migrate_And_Maintenance'Access,
         "LFS: migrate import/export + ls-files/fsck/prune maintenance");
      Register_Routine
        (T, Mv_Into_Directory_Matches_Git'Access,
         "Mv: FILE DIR/ and FILE DIR both move into the directory");
      Register_Routine
        (T, Blame_Matches_Git'Access,
         "Blame: default annotation matches git byte-for-byte");
      Register_Routine
        (T, Switch_Matches_Git'Access,
         "Switch: -c/-/branch/--detach output matches git byte-for-byte");
      Register_Routine
        (T, Bisect_Matches_Git'Access,
         "Bisect: start/good/bad/log/terms/reset match git byte-for-byte");
      Register_Routine
        (T, Show_Branch_Matches_Git'Access,
         "Show-branch: matrix/naming/list match git byte-for-byte");
      Register_Routine
        (T, Merge_File_Matches_Git'Access,
         "Merge-file: clean/conflict/diff3/favor/marker/combine match git");
      Register_Routine
        (T, Rerere_Matches_Git'Access,
         "Rerere: status/remaining/clear match git");
      Register_Routine
        (T, Merge_Conflict_Matches_Git'Access,
         "Merge: conflict file/stages/rr-cache/-Xours match git");
      Register_Routine
        (T, Merge_Rename_And_Whitespace_Matches_Git'Access,
         "Merge: rename labels and -Xignore-space-change match git");
      Register_Routine
        (T, Merge_Untested_Classes_Match_Git'Access,
         "Merge: auto-merging line, merge driver, renormalize match git");
      Register_Routine
        (T, Status_And_Blame_Match_Git'Access,
         "Status/blame: mode change, untracked dirs, attribution match git");
      Register_Routine
        (T, Diff_Engine_Matches_Git'Access,
         "Diff: hunks (indent heuristic), log -p, show rev:path match git");
      Register_Routine
        (T, History_Tools_Match_Git'Access,
         "CLI Integration: commit-graph/fast-export/filter-branch match git");
      Register_Routine
        (T, Merge_Plumbing_Matches_Git'Access,
         "CLI Integration: merge-index/merge-one-file + strategy backends "
         & "match git");
      Register_Routine
        (T, Merge_Tree_And_Pack_Plumbing_Match_Git'Access,
         "CLI Integration: merge-tree + show-index/unpack-file/prune-packed "
         & "match git");
      Register_Routine
        (T, Plumbing_Queries_Match_Git'Access,
         "CLI Integration: ls-remote/check-attr/check-mailmap/for-each-repo "
         & "match git");
      Register_Routine
        (T, Subtree_Matches_Git'Access,
         "CLI Integration: subtree add/split match git");
      Register_Routine
        (T, Bisect_Run_And_Patch_Id_Match_Git'Access,
         "Bisect run and patch-id match git");
      Register_Routine
        (T, Hook_Run_Matches_Git'Access,
         "Hook: run output and exit codes match git");
      Register_Routine
        (T, Maintenance_Run_Matches_Git'Access,
         "Maintenance: run is silent, valid, and rejects bad tasks like git");
      Register_Routine
        (T, Interpret_Trailers_Matches_Git'Access,
         "Interpret-trailers: output matches git byte-for-byte");
      Register_Routine
        (T, Stripspace_Matches_Git'Access,
         "Stripspace: default/-s/-c output matches git byte-for-byte");
      Register_Routine
        (T, Check_Ref_Format_Matches_Git'Access,
         "Check-ref-format: validity and --normalize match git");
      Register_Routine
        (T, Mktree_Matches_Git'Access,
         "Mktree: tree oid matches git across sort/subtree/mode cases");
      Register_Routine
        (T, Mktag_Matches_Git'Access,
         "Mktag: tag oid matches git and rejects a type mismatch");
      Register_Routine
        (T, Fmt_Merge_Msg_Matches_Git'Access,
         "Fmt-merge-msg: merge message matches git across grouping cases");
      Register_Routine
        (T, Get_Tar_Commit_Id_Matches_Git'Access,
         "Get-tar-commit-id: recovers the commit id from git and version tars");
      Register_Routine
        (T, Diff_Plumbing_Matches_Git'Access,
         "Diff plumbing: diff-tree/diff-index/diff-files match git raw output");
      Register_Routine
        (T, Replace_Matches_Git'Access,
         "Replace: ref management and read-path honoring match git");
      Register_Routine
        (T, Shortlog_Matches_Git'Access,
         "Shortlog: -s/-n/-sn output matches git byte-for-byte");
      Register_Routine
        (T, Diff_Name_Only_Matches_Git'Access,
         "Diff: --name-only/--name-status match git (A/D/M)");
      Register_Routine
        (T, Extra_Plumbing_Matches_Git'Access,
         "Plumbing: var/count-objects/@{n}/name-rev/%(upstream) match git");
      Register_Routine
        (T, Cat_File_Batch_All_Objects_Matches_Git'Access,
         "Cat-file: --batch-all-objects enumerates loose+packed like git");
      Register_Routine
        (T, Plumbing_Matches_Git'Access,
         "Plumbing: rev-parse/write-tree/ls-files/hash-object match git");
      Register_Routine
        (T, Credential_Helper_Protocol_Matches_Git'Access,
         "Credential: fill/approve/reject drive the configured helper");
      Register_Routine
        (T, Push_Multiple_And_Glob_Refspecs'Access,
         "Push: multiple refspecs and wildcard refspec update the remote");
      Register_Routine
        (T, Pull_Fast_Forward_And_Up_To_Date'Access,
         "Pull: fast-forward then already up to date");
      Register_Routine
        (T, Pull_Without_Upstream_Fails'Access,
         "Pull: without tracking information fails");
      Register_Routine
        (T, Cherry_Pick_CLI_Merge_Mainline_Options'Access,
         "Cherry-pick CLI: replays merge commits with mainline options");
      Register_Routine
        (T, Cherry_Pick_CLI_Invalid_Mainline_No_Mutation'Access,
         "Cherry-pick CLI: invalid mainline rejects without mutation");
      Register_Routine
        (T, Revert_CLI_Merge_Mainline_Options'Access,
         "Revert CLI: replays merge commits with mainline options");
      Register_Routine
        (T, Revert_CLI_Invalid_Mainline_No_Mutation'Access,
         "Revert CLI: invalid mainline rejects without mutation");
      Register_Routine
        (T, Log_Merge_History_Matches_Git'Access,
         "Log: merge history walks all parents (git parity)");
      Register_Routine
        (T, Apply_Index_Precondition_Matches_Git'Access,
         "Apply: --index honours the worktree-matches-index precondition");
      Register_Routine
        (T, Clean_Nested_Repo_Matches_Git'Access,
         "Clean: -fd preserves a nested git repo (needs -ff)");
      Register_Routine
        (T, Archive_Byte_Identical_To_Git'Access,
         "Archive: streams to stdout, tar byte-identical to git");
      Register_Routine
        (T, Notes_Add_Overwrite_Matches_Git'Access,
         "Notes: add refuses to clobber an existing note without -f");
      Register_Routine
        (T, Commit_Option_Surface_Matches_Git'Access,
         "Commit: git's option surface, template, merge/pick conclusion");
      Register_Routine
        (T, Checkout_Option_Surface_Matches_Git'Access,
         "Checkout/switch: git's option surface, carried edits, paths");
      Register_Routine
        (T, Add_Option_Surface_Matches_Git'Access,
         "Add: git's option surface, -N, --chmod, --renormalize, refusals");
      Register_Routine
        (T, Rebase_Option_Surface_Matches_Git'Access,
         "Rebase: git's option surface, exec/autosquash/empty, conflicts");
      Register_Routine
        (T, Diff_Option_Surface_Matches_Git'Access,
         "Diff: git's option surface, whitespace, color, check, submodules");
      Register_Routine
        (T, Log_Option_Surface_Matches_Git'Access,
         "Log: git's option surface, dates, walk, layouts, formats, merges");
      Register_Routine
        (T, Show_Option_Surface_Matches_Git'Access,
         "Show: git's option surface, combined diffs, objects, walk forms");
      Register_Routine
        (T, Blame_Option_Surface_Matches_Git'Access,
         "Blame: git's option surface, -L forms, -M/-C, ignore-rev, reverse");
      Register_Routine
        (T, Describe_Option_Surface_Matches_Git'Access,
         "Describe: git's option surface, candidates, contains, blobs, dirty");
      Register_Routine
        (T, Shortlog_Option_Surface_Matches_Git'Access,
         "Shortlog: git's option surface, groups, wrapping, stdin records");
      Register_Routine
        (T, Grep_Option_Surface_Matches_Git'Access,
         "Grep: git's option surface, expressions, context, sources, errors");
      Register_Routine
        (T, Notes_Option_Surface_Matches_Git'Access,
         "Notes: git's option surface, editor, copy/rewrite, merge strategies");
      Register_Routine
        (T, Tag_Option_Surface_Matches_Git'Access,
         "Tag: git's option surface, listing filters, columns, editor, reflog");
      Register_Routine
        (T, Branch_Option_Surface_Matches_Git'Access,
         "Branch: git's option surface, listing formats, tracking, rename, delete");
      Register_Routine
        (T, Stash_Option_Surface_Matches_Git'Access,
         "Stash: git's option surface, push modes, apply/pop merge, show, store");
      Register_Routine
        (T, Worktree_Option_Surface_Matches_Git'Access,
         "Worktree: git's option surface, add DWIM, list, lock, move, prune");
      Register_Routine
        (T, Worktree_Repair_And_Unborn_Match_Git'Access,
         "Worktree: repair both directions, an unborn HEAD, the flag spellings");
      Register_Routine
        (T, Fast_Import_Stream_Matches_Git'Access,
         "Fast-import: author defaults to committer, short modes are files");
      Register_Routine
        (T, Checkout_Branch_Attaches_Head_Matches_Git'Access,
         "Checkout: <branch> attaches HEAD, non-branch detaches");
      Register_Routine
        (T, Config_Quoting_And_Unset_Matches_Git'Access,
         "Config: value quoting/escaping and multivar unset match git");
      Register_Routine
        (T, Commit_Tree_And_Mktree_Matches_Git'Access,
         "Commit-tree joins -m; mktree rejects malformed/type-mismatch");
      Register_Routine
        (T, Fast_Export_Import_Matches_Git'Access,
         "Fast-export tags/short-ref and fast-import no-from match git");
      Register_Routine
        (T, Index_Pack_Keep_And_Merge_File_Binary'Access,
         "index-pack --keep writes .keep; merge-file refuses binary");
      Register_Routine
        (T, Merge_Backends_Match_Git'Access,
         "merge-recursive virtual base and merge-resolve precondition");
      Register_Routine
        (T, Correctness_Batch_Matches_Git'Access,
         "describe/init--bare/notes/config-unset correctness match git");
      Register_Routine
        (T, Mktag_Fsck_Matches_Git'Access,
         "mktag runs git's strict fsck (email/date/tz/name/extra-header)");
      Register_Routine
        (T, Grep_Count_Diff_Match_Git'Access,
         "grep binary / count-objects -H / diff mode-change match git");
      Register_Routine
        (T, Ls_Files_Raw_Diff_Mode_Match_Git'Access,
         "ls-files -m deletes; diff-files/diff-index raw mode match git");
      Register_Routine
        (T, Bisect_Catfile_Z_Match_Git'Access,
         "bisect good-ancestor check; cat-file -z NUL input match git");
      Register_Routine
        (T, Plumbing_Errors_And_Init_Match_Git'Access,
         "hash-object/get-tar exit 128; init idempotent; merge-tree unrelated");
      Register_Routine
        (T, Check_Ignore_Path_Errors_Match_Git'Access,
         "check-ignore rejects empty and outside-repo paths (exit 128)");
      Register_Routine
        (T, Check_Ref_Format_And_Diff_Tree_Match_Git'Access,
         "check-ref-format --branch exits; diff-tree merge prints nothing");
      Register_Routine
        (T, Mv_Directory_Matches_Git'Access,
         "mv renames a tracked directory (index + cleanup) like git");
      Register_Routine
        (T, Rev_Zero_Checkout_Index_Diff_Files_Match_Git'Access,
         "rev^0 peels; checkout-index missing path; diff-files -p");
      Register_Routine
        (T, Diff_Rev_And_Diff_Index_Patch_Match_Git'Access,
         "diff <rev> tree-vs-worktree; diff-index -p patch output");
      Register_Routine
        (T, Diff_Renames_Match_Git'Access,
         "diff rename detection (similarity/stat/-M/diff.renames) matches git");
      Register_Routine
        (T, Format_Patch_Binary_Matches_Git'Access,
         "format-patch emits an appliable GIT binary patch");
      Register_Routine
        (T, Commit_Timestamp_Is_Unix_Time'Access,
         "commit/reflog/var timestamps are real Unix time (not local-epoch)");
      Register_Routine
        (T, Clone_Config_Excludes_Global'Access,
         "clone config excludes the global config and matches git");
      Register_Routine
        (T, Mailsplit_Matches_Git'Access,
         "mailsplit: Maildir, CRLF, empty and bare mailboxes match git");
      Register_Routine
        (T, Name_Rev_Matches_Git'Access,
         "name-rev walks all parents and matches git (incl. <tip>^2)");
      Register_Routine
        (T, Ls_Files_Control_Chars_Match_Git'Access,
         "ls-files lists and C-quotes control-character paths like git");
      Register_Routine
        (T, Cherry_Pick_Conflict_State_Matches_Git'Access,
         "cherry-pick conflict/empty state is git-readable");
      Register_Routine
        (T, Merge_No_Commit_And_Modify_Delete_Match_Git'Access,
         "merge --no-commit fast-forwards; modify/delete named like git");
      Register_Routine
        (T, Checkout_Exec_Bits_Match_Git'Access,
         "checkout/clone exec bits honour the umask like git");
      Register_Routine
        (T, Interpret_Trailers_Edge_Cases_Match_Git'Access,
         "interpret-trailers: divider, unfold and separator match git");
      Register_Routine
        (T, Diff_Files_And_Ls_Tree_Pathspecs_Match_Git'Access,
         "diff-files/ls-tree pathspec operands match git");
      Register_Routine
        (T, Ls_Remote_Refs_And_Patterns_Match_Git'Access,
         "ls-remote --refs and ref patterns match git");
      Register_Routine
        (T, Credential_Fill_Validation_Matches_Git'Access,
         "credential fill rejects a record missing host/protocol");
      Register_Routine
        (T, Merge_Index_Exit_Codes_Match_Git'Access,
         "merge-index exit codes and missing-path error match git");
      Register_Routine
        (T, Fetch_Head_Matches_Git'Access,
         "fetch records FETCH_HEAD like git");
      Register_Routine
        (T, Index_Pack_Output_Matches_Git'Access,
         "index-pack -o and --stdin output match git");
      Register_Routine
        (T, Mailinfo_Headers_Match_Git'Access,
         "mailinfo decodes encoded-words and cleans the subject like git");
      Register_Routine
        (T, Difftool_Sides_Match_Git'Access,
         "difftool compares index/worktree and HEAD/index like git");
      Register_Routine
        (T, Check_Attr_Operands_Match_Git'Access,
         "check-attr attribute/path operand split matches git");
      Register_Routine
        (T, For_Each_Repo_Stops_On_Failure'Access,
         "for-each-repo stops at the first failing repository");
      Register_Routine
        (T, Fmt_Merge_Msg_Grouping_Matches_Git'Access,
         "fmt-merge-msg groups refs per source like git");
      Register_Routine
        (T, Commit_Graph_And_Maintenance_Match_Git'Access,
         "commit-graph write gating and maintenance tasks match git");
      Register_Routine
        (T, Hook_Run_And_Mktree_Match_Git'Access,
         "hook run honours config hooks; mktree rejects blank lines");
      Register_Routine
        (T, Lfs_Pointer_And_Status_Match_Git_Lfs'Access,
         "lfs pointer bytes and status --porcelain match git-lfs");
      Register_Routine
        (T, Midx_Verify_And_Bundle_All_Match_Git'Access,
         "midx verify catches structural corruption; bundle --all is complete");
      Register_Routine
        (T, Filter_Branch_And_Repack_Artifacts_Match_Git'Access,
         "filter-branch prunes empty commits; repack writes git's artifacts");
      Register_Routine
        (T, Format_Patch_Mbox_Matches_Git'Access,
         "format-patch mbox (diffstat, -<n>, separators) matches git");
   end Register_Tests;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("CLI Integration");
   end Name;

end CLI_Integration_Tests;
