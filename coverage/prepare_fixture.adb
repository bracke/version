with Project_Tools.Files;
with Fixture_Programs;
with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Parity_Commands; use Parity_Commands;

--  Run only inside a fresh, disposable repository with an isolated HOME.
--  Compiled hooks and editors installed here are inputs for individual cases.
procedure Prepare_Fixture (Name, Scratch : String) is
   package D renames Ada.Directories;
   package Env renames Ada.Environment_Variables;
   package IO renames Ada.Streams.Stream_IO;
   use type D.File_Size;
   Root : constant String := D.Current_Directory;
   LF : constant Character := ASCII.LF;
   HT : constant Character := ASCII.HT;
   NUL : constant Character := ASCII.NUL;

   procedure Write (Path, Data : String; Add : Boolean := False) is
      F : IO.File_Type;
   begin
      if Add then
         IO.Open (F, IO.Append_File, Path);
      else
         IO.Create (F, IO.Out_File, Path);
      end if;
      String'Write (IO.Stream (F), Data);
      IO.Close (F);
   end Write;

   procedure Replace_Line (Source, Before, After : String; Target : String := "") is
      Data : constant String := Project_Tools.Files.Read_Raw_File (Source);
      First : Positive := Data'First;
   begin
      for I in Data'Range loop
         if Data (I) = LF then
            if Data (First .. I - 1) = Before
              or else (Before = "object " and then I - First >= 7 and then Data (First .. First + 6) = Before)
            then
               Write ((if Target = "" then Source else Target), Data (1 .. First - 1) & After & Data (I .. Data'Last));
               return;
            end if;
            First := I + 1;
         end if;
      end loop;
      raise Program_Error with "missing fixture line " & Before & " in " & Source;
   end Replace_Line;

   procedure Append_File (Source, Target : String) is
      F : IO.File_Type;
      Data : String (1 .. Natural (D.Size (Source)));
   begin
      IO.Open (F, IO.In_File, Source);
      String'Read (IO.Stream (F), Data);
      IO.Close (F);
      Write (Target, Data, Add => True);
   end Append_File;

   procedure Copy_Index is
      Search : D.Search_Type;
      Item : D.Directory_Entry_Type;
   begin
      D.Start_Search (Search, ".git/objects/pack", "*.idx");
      D.Get_Next_Entry (Search, Item);
      D.Copy_File (D.Full_Name (Item), "idx.bin");
      D.End_Search (Search);
   end Copy_Index;

   procedure Git (Params : Args; Output : String := ""; Seconds : Natural := 0; Author : String := "") is
      Date : constant String := Img (1_700_000_000 + Seconds) & " +0000";
      Log : constant String := (if Output = "" then Scratch else Output);
      Code : Integer;
   begin
      if Seconds > 0 then
         Env.Set ("GIT_AUTHOR_DATE", Date);
         Env.Set ("GIT_COMMITTER_DATE", Date);
      end if;
      if Author /= "" then
         Env.Set ("GIT_AUTHOR_NAME", Author);
         Env.Set ("GIT_AUTHOR_EMAIL", Ada.Characters.Handling.To_Lower (Author) & "@e");
      end if;
      Code := Execute ("git", Params, Log, Merge_Errors => Output = "");
      if Seconds > 0 then
         Env.Set ("GIT_AUTHOR_DATE", Base_Date);
         Env.Set ("GIT_COMMITTER_DATE", Base_Date);
      end if;
      if Author /= "" then
         Env.Clear ("GIT_AUTHOR_NAME");
         Env.Clear ("GIT_AUTHOR_EMAIL");
      end if;
      if Code /= 0 then
         raise Program_Error with Name & " setup failed at git " & Str (Params (1)) & " (exit " & Img (Code) & ")";
      end if;
   end Git;

   function Revision (Ref : String) return String is
      F : Ada.Text_IO.File_Type;
   begin
      Git ([U ("rev-parse"), U (Ref)], Output => Scratch);
      Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Scratch);
      return Result : constant String := Ada.Text_IO.Get_Line (F) do
         Ada.Text_IO.Close (F);
      end return;
   end Revision;

   procedure Commit (Message : String; Seconds : Natural; Author : String := "") is
   begin
      Git ([U ("commit"), U ("-qm"), U (Message)], Seconds => Seconds, Author => Author);
   end Commit;

   procedure Save (Message : String; Seconds : Natural := 0; Author : String := "") is
   begin
      Git ([U ("add"), U ("-A")]);
      Commit (Message, Seconds, Author);
   end Save;

   --  Check the interrupted operation and the index before testing recovery.
   procedure Conflict (Params : Args; Path : String) is
      Marker : constant String :=
        (if Str (Params (1)) = "am" then ".git/rebase-apply/next"
         elsif Str (Params (1)) = "merge" then ".git/MERGE_HEAD"
         else ".git/CHERRY_PICK_HEAD");
      Code : constant Integer := Execute ("git", Params, Scratch);
   begin
      if Code not in 1 | 128 or else not D.Exists (Marker) then
         raise Program_Error with Name & " expected " & Marker;
      end if;
      if Path /= "" then
         Git ([U ("ls-files"), U ("-u"), U ("--"), U (Path)], Output => Scratch);
         if D.Size (Scratch) = 0 then
            raise Program_Error with Name & " expected unmerged " & Path;
         end if;
      end if;
   end Conflict;


   procedure Make_Auxcmd is
      Topic, Other, Version_Tag : Text;
   begin
      --  Fixture for the auxiliary commands: fmt-merge-msg, credential, difftool,
      --  for-each-repo, repo and the error paths of help.
      --  Everything here is built with real `git`, so the two clones are byte
      --  identical and every object id below is the same in both.

      Git ([U ("config"), U ("user.name"), U ("T")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);

      Write ("f.txt", "a" & LF);
      Write ("g.txt", "one" & LF);
      Save ("base");

      --  A side branch with two commits, so `fmt-merge-msg --log` has something to
      --  summarise and difftool has a real content difference to show.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("topic")]);
      Write ("f.txt", "b" & LF, Add => True);
      Git ([U ("commit"), U ("-qam"), U ("topic: first change")]);
      Write ("f.txt", "c" & LF, Add => True);
      Git ([U ("commit"), U ("-qam"), U ("topic: second change")]);

      --  A second side branch, for the multi-head merge message shapes.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("other"), U ("main")]);
      Write ("g.txt", "two" & LF, Add => True);
      Git ([U ("commit"), U ("-qam"), U ("other: a change")]);

      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Git ([U ("tag"), U ("-a"), U ("v1"), U ("-m"), U ("release one"), U ("topic")]);

      --  FETCH_HEAD-shaped inputs for fmt-merge-msg. The format is
      --    <sha> TAB <"not-for-merge"|""> TAB <description>
      --  and the description decides the whole wording of the message.
      Topic := U (Revision ("topic"));
      Other := U (Revision ("other"));
      Version_Tag := U (Revision ("v1^{commit}"));

      Write ("fm-branch.txt", Str (Topic) & HT & HT & "branch 'topic' of ../src" & LF);
      Write ("fm-tag.txt", Str (Version_Tag) & HT & HT & "tag 'v1' of ../src" & LF);
      Write ("fm-two.txt", Str (Topic) & HT & HT & "branch 'topic' of ../src" & LF & Str (Other) & HT & HT &
           "branch 'other' of ../src" & LF);
      Write ("fm-nfm.txt", Str (Topic) & HT & "not-for-merge" & HT & "branch 'topic' of ../src" & LF);
      Write ("fm-mixed.txt", Str (Topic) & HT & HT & "branch 'topic' of ../src" & LF & Str (Other) & HT &
           "not-for-merge" & HT & "branch 'other' of ../src" & LF);
      --  A local branch has no "of <url>" suffix at all.
      Write ("fm-local.txt", Str (Topic) & HT & HT & "branch 'topic'" & LF);
      --  Merging the remote's default head is spelled differently again.
      Write ("fm-head.txt", Str (Topic) & HT & HT & "HEAD of ../src" & LF);
      --  A commit fetched by raw object name.
      Write ("fm-commit.txt", Str (Topic) & HT & HT & "commit '" & Str (Topic) & "' of ../src" & LF);
      Write ("fm-empty.txt", "");

      --  Print only the base names and contents of temporary files.
      Fixture_Programs.Install ("diff-tool", Fixture_Programs.Diff_Tool);

      --  Use Git's installed helper with a private store for each side.
      Git ([U ("--exec-path")], Output => Scratch);
      declare
         File : Ada.Text_IO.File_Type;
      begin
         Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Scratch);
         declare
            Helper : constant String := Ada.Text_IO.Get_Line (File) & "/git-credential-store";
         begin
            Ada.Text_IO.Close (File);
            Git ([U ("config"), U ("credential.helper"), U (Helper & " --file=.git/creds")]);
         end;
      end;
      Write (".git/creds", "https://u:p@example.invalid" & LF & "https://other:pw@second.invalid" & LF);

      --  for-each-repo reads a multi-valued config key holding repository paths.
      Git ([U ("config"), U ("--add"), U ("parity.repos"), U (D.Current_Directory)]);
   end Make_Auxcmd;

   procedure Make_Basic is
   begin
      D.Create_Path ("sub");
      Write ("tracked.txt", "l1" & LF & "l2" & LF & "l3" & LF);
      Write ("sub/nested.txt", "x" & LF);
      Save ("first commit");
      Write ("tracked.txt", "l1" & LF & "CHANGED" & LF & "l3" & LF);
      Write ("staged.txt", "staged" & LF);
      Git ([U ("add"), U ("staged.txt")]);
      Write ("untracked.txt", "untracked" & LF);
      Write ("ignored.log", "ign" & LF);
      Write (".gitignore", "*.log" & LF);
      Git ([U ("add"), U (".gitignore")]);
      Git ([U ("commit"), U ("-qm"), U ("second commit")]);
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("tag"), U ("-a"), U ("v2"), U ("-m"), U ("annotated")]);
      Git ([U ("branch"), U ("feature")]);
   end Make_Basic;

   procedure Make_Blame is
   begin
      --  Two commits touching the same file, so lines have distinct origins, plus a
      --  working-tree edit on top.
      Write ("f.txt", "alpha" & LF & "beta" & LF);
      Write ("g.txt", "once" & LF);
      Save ("first");
      Write ("f.txt", "alpha" & LF & "beta" & LF & "gamma" & LF);
      Save ("second");
      --  A whitespace-only reindent of a line, so `blame -w` attributes it to the
      --  original commit while a plain blame credits this one.
      Write ("f.txt", "  alpha" & LF & "beta" & LF & "gamma" & LF);
      Save ("reindent");
      Write ("f.txt", "  alpha" & LF & "EDITED" & LF & "gamma" & LF & "APPENDED" & LF);
      Write ("u.txt", "untracked" & LF);
      Write ("s.txt", "staged" & LF);
      Git ([U ("add"), U ("s.txt")]);
   end Make_Blame;

   procedure Make_Configtext is
   begin
      --  Repo-local config with several value shapes: a multi-valued key, a
      --  subsection with a dotted name, a bool, an int with a unit suffix, and a
      --  key whose value needs quoting on output.
      Git ([U ("config"), U ("user.name"), U ("T")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("config"), U ("core.bare"), U ("false")]);
      Git ([U ("config"), U ("core.abbrev"), U ("12")]);
      Git ([U ("config"), U ("core.bigFileThreshold"), U ("1m")]);
      Git ([U ("config"), U ("alias.st"), U ("status")]);
      Git ([U ("config"), U ("alias.lg"), U ("log --oneline")]);
      Git ([U ("config"), U ("--add"), U ("remote.origin.fetch"), U ("+refs/heads/*:refs/remotes/origin/*")]);
      Git ([U ("config"), U ("--add"), U ("remote.origin.fetch"), U ("+refs/tags/*:refs/tags/*")]);
      Git ([U ("config"), U ("remote.origin.url"), U ("https://example.invalid/r.git")]);
      Git ([U ("config"), U ("branch.main.remote"), U ("origin")]);
      Git ([U ("config"), U ("url.git@example.invalid:.insteadOf"), U ("https://example.invalid/")]);
      Git ([U ("config"), U ("section.emptyvalue"), U ("")]);
      Git ([U ("config"), U ("section.trailingspace"), U ("a b ")]);
      Git ([U ("config"), U ("section.number"), U ("42")]);
      Git ([U ("config"), U ("section.boolTrue"), U ("yes")]);
      Git ([U ("config"), U ("section.boolFalse"), U ("off")]);

      --  An attributes file exercising a plain pattern, a directory pattern, a
      --  negated attribute, a set-to-value attribute and a macro-ish builtin.
      Write (".gitattributes", "*.txt text" & LF & "*.bin -text binary" & LF & "*.md text diff=markdown" & LF &
           "sub/** export-ignore" & LF & "nested.c whitespace=indent,trail" & LF & "unset.txt -diff" & LF);
      D.Create_Path ("sub");
      Write ("sub/nested.txt", "x" & LF);
      Write ("a.txt", "x" & LF);
      Write ("a.bin", "x" & LF);
      Write ("a.md", "x" & LF);

      --  A mailmap covering all four of git's entry shapes.
      Write (".mailmap", "Proper Name <proper@example.com> <commit@example.com>" & LF &
           "<proper@example.com> <other@example.com>" & LF & "Renamed Only <rename@example.com>" & LF &
           "Complex Name <complex@example.com> Old Name <old@example.com>" & LF);

      Save ("base");

      --  Message bodies for stripspace / interpret-trailers.
      Write ("msg.txt", LF & LF & "subject here" & LF & LF & LF & LF & "body line" & LF & LF & LF);
      Write ("cmsg.txt", "# a comment" & LF & "real line" & LF & LF & "# another" & LF);
      Write ("plain.txt", "plain body" & LF);
      Write ("empty.txt", "");
      Write ("trailers.txt", "subject" & LF & LF & "body" & LF & LF & "Signed-off-by: A <a@e>" & LF &
           "Acked-by: B <b@e>" & LF);
      Write ("folded.txt", "subject" & LF & LF & "body" & LF & LF & "Signed-off-by: A" & LF & " <continued>" & LF);
      Write ("notrailer.txt", "subject" & LF & LF & "body text" & LF);
      Write ("ws.txt", "  leading and trailing   " & LF & HT & HT & "tabs" & HT & HT & LF);

      --  An mbox with two messages for mailsplit, and a single mail for mailinfo.
      Write ("box.mbox", "From nobody Mon Sep 17 00:00:00 2001" & LF & "From: A U Thor <author@example.com>" & LF &
           "Date: Mon, 1 Jan 2024 00:00:00 +0000" & LF & "Subject: [PATCH 1/2] first change" & LF & LF &
           "First body." & LF & "---" & LF & " f | 1 +" & LF);
      Write ("box.mbox", "From nobody Mon Sep 17 00:00:00 2001" & LF & "From: A U Thor <author@example.com>" & LF &
           "Date: Mon, 1 Jan 2024 00:00:01 +0000" & LF & "Subject: [PATCH 2/2] second change" & LF & LF &
           "Second body." & LF, Add => True);
      --  An mbox whose From_ line lacks a date, which git rejects as corrupt.
      Write ("nodate.mbox", "From nobody" & LF & "From: A <a@e>" & LF & "Subject: s" & LF & LF & "body" & LF);
      --  mailsplit refuses to create its output directory, so pre-create them.
      D.Create_Path ("out");
      D.Create_Path ("out2");
      D.Create_Path ("out3");
      D.Create_Path ("out4");
      D.Create_Path ("out5");
      D.Create_Path ("out6");
      D.Create_Path ("out7");
      D.Create_Path ("out8");
      D.Create_Path ("out9");
      D.Create_Path ("out10");

      Write ("one.mail", "From: A U Thor <author@example.com>" & LF & "Date: Mon, 1 Jan 2024 00:00:00 +0000" & LF &
           "Subject: [PATCH] the subject" & LF & LF & "The body." & LF & LF &
           "Signed-off-by: A U Thor <author@example.com>" & LF & "---" & LF & " f | 1 +" & LF & "diff --git a/f b/f" &
           LF);

      --  A hook that prints its arguments, so `hook run` is observable on stdout.
      D.Create_Path (".git/hooks");
      Fixture_Programs.Install (".git/hooks/post-checkout", Fixture_Programs.Print_Hook);
   end Make_Configtext;

   procedure Make_Diffplumb is
   begin
      --  History shaped so that one commit-to-commit diff exercises every change
      --  type the plumbing has to classify: modify, add, delete, pure rename, mode
      --  change, binary change, and a change below a subdirectory.
      Write ("a.txt", "1" & LF & "2" & LF & "3" & LF & "4" & LF & "5" & LF & "6" & LF & "7" & LF & "8" & LF & "9" &
           LF & "10" & LF);
      Write ("b.txt", "renameme one" & LF & "renameme two" & LF & "renameme three" & LF);
      Write ("del.txt", "gone" & LF);
      Write ("keep.txt", "keep" & LF);
      Write ("bin.dat", "bin" & NUL & ASCII.SOH & ASCII.STX & " one" & LF);
      Write ("mode.dat", "mode fixture" & LF);
      D.Create_Path ("sub");
      Write ("sub/nested.txt", "nested one" & LF);
      Save ("c1");
      Git ([U ("tag"), U ("base")]);

      Write ("a.txt", "1" & LF & "2" & LF & "THREE" & LF & "4" & LF & "5" & LF & "6" & LF & "7" & LF & "8" & LF & "9" &
           LF & "10" & LF);
      Git ([U ("rm"), U ("-q"), U ("del.txt")]);
      Write ("new.txt", "added" & LF);
      Git ([U ("mv"), U ("b.txt"), U ("renamed.txt")]);
      Run ("chmod", [U ("+x"), U ("mode.dat")]);
      Write ("bin.dat", "bin" & NUL & ASCII.SOH & ASCII.STX & " two" & LF);
      Write ("sub/nested.txt", "nested two" & LF);
      Save ("c2");
      Git ([U ("tag"), U ("tip")]);

      --  A side branch off base that touches only keep.txt, so merging it into main
      --  is a clean three-way merge with no overlap.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side"), U ("base")]);
      Write ("keep.txt", "keep" & LF & "side line" & LF);
      Save ("side");

      --  A second branch off base that rewrites the same a.txt line main did, so a
      --  merge against main must report a content conflict.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("other"), U ("base")]);
      Write ("a.txt", "1" & LF & "2" & LF & "OTHER" & LF & "4" & LF & "5" & LF & "6" & LF & "7" & LF & "8" & LF & "9" &
           LF & "10" & LF);
      Save ("other");
      Git ([U ("checkout"), U ("-q"), U ("main")]);

      --  Leave the index and the worktree each differing from HEAD in a distinct
      --  way: diff-index has to tell "index vs tree" from "worktree vs tree".
      Write ("a.txt", "1" & LF & "2" & LF & "THREE" & LF & "4" & LF & "5" & LF & "6" & LF & "7" & LF & "8" & LF & "9" &
           LF & "WORKTREE" & LF);
      Write ("staged.txt", "staged only" & LF);
      Git ([U ("add"), U ("staged.txt")]);
      Write ("keep.txt", "keep" & LF & "staged" & LF);
      Git ([U ("add"), U ("keep.txt")]);
      Write ("keep.txt", "keep" & LF & "staged" & LF & "worktree" & LF);

      --  Patches for `apply`, generated from real diffs so they are known-good. The
      --  worktree already holds the tip content, so the tip->base direction is the
      --  one that applies; the base->tip direction is kept as the "does not apply"
      --  case, since a patch already present must be rejected rather than doubled.
      Git ([U ("diff"), U ("tip"), U ("base"), U ("--"), U ("new.txt")], Output => "p-del.patch");
      Git ([U ("diff"), U ("tip"), U ("base"), U ("--"), U ("del.txt")], Output => "p-add.patch");
      Git ([U ("diff"), U ("tip"), U ("base"), U ("--"), U ("a.txt")], Output => "p-mod.patch");
      Git ([U ("diff"), U ("-M"), U ("tip"), U ("base"), U ("--"), U ("b.txt"), U ("renamed.txt")],
           Output => "p-rename.patch");
      Git ([U ("diff"), U ("tip"), U ("base"), U ("--"), U ("mode.dat")], Output => "p-mode.patch");
      Git ([U ("diff"), U ("--binary"), U ("tip"), U ("base"), U ("--"), U ("bin.dat")], Output => "p-bin.patch");
      Git ([U ("diff"), U ("tip"), U ("base")], Output => "p-all.patch");
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("a.txt")], Output => "p-fwd.patch");
      Write ("p-bad.patch", "diff --git a/keep.txt b/keep.txt" & LF & "index 0000000..1111111 100644" & LF &
           "--- a/keep.txt" & LF & "+++ b/keep.txt" & LF & "@@ -1 +1,2 @@" & LF & " nomatch" & LF & "+extra" & LF);
      Write ("p-ws.patch", "diff --git a/keep.txt b/keep.txt" & LF & "--- a/keep.txt" & LF & "+++ b/keep.txt" & LF &
           "@@ -1,3 +1,4 @@" & LF & " keep" & LF & " staged" & LF & " worktree" & LF & "+trailing   " & LF);
      Write ("p-junk.patch", "not a patch at all" & LF & "just some text" & LF);
   end Make_Diffplumb;

   procedure Make_Diffplumb2 is
   begin
      --  A repository whose only purpose is to manufacture patch files with known
      --  shapes, so `patch-id` and `apply` can be probed one property at a time.
      Write ("f1.txt", "f1 a" & LF & "f1 b" & LF & "f1 c" & LF & "f1 d" & LF & "f1 e" & LF);
      Write ("f2.txt", "f2 a" & LF & "f2 b" & LF & "f2 c" & LF & "f2 d" & LF & "f2 e" & LF);
      Write ("f3.txt", "f3 a" & LF & "f3 b" & LF & "f3 c" & LF & "f3 d" & LF & "f3 e" & LF);
      Write ("r-old.txt", "r a" & LF & "r b" & LF & "r c" & LF);
      Write ("m.dat", "mode fixture" & LF);
      Write ("bin.dat", "bin" & NUL & ASCII.SOH & ASCII.STX & " one" & LF);
      Write ("nl.txt", "no newline here");
      for I in 1 .. 40 loop
         Write ("big.txt", "pad " & Img (I) & LF, Add => I > 1);
      end loop;
      Save ("c1");
      Git ([U ("tag"), U ("base")]);

      Replace_Line ("f1.txt", "f1 c", "f1 CHANGED");
      Replace_Line ("f2.txt", "f2 c", "f2 CHANGED");
      Replace_Line ("f3.txt", "f3 c", "f3 CHANGED");
      Git ([U ("mv"), U ("r-old.txt"), U ("r-new.txt")]);
      Run ("chmod", [U ("+x"), U ("m.dat")]);
      Write ("bin.dat", "bin" & NUL & ASCII.SOH & ASCII.STX & " two" & LF);
      Write ("nl.txt", "no newline here" & LF);
      Replace_Line ("big.txt", "pad 30", "pad THIRTY");
      Save ("c2");
      Git ([U ("tag"), U ("tip")]);

      --  Single-file patches, the building blocks for the ordering probes.
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("f1.txt")], Output => "q-f1.patch");
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("f2.txt")], Output => "q-f2.patch");
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("f3.txt")], Output => "q-f3.patch");
      --  The same two file sections in both orders. A stable patch-id must hash
      --  these identically and an unstable one must not, so the pair pins which
      --  mode is which.
      Run ("cat", [U ("q-f1.patch"), U ("q-f2.patch")], "q-12.patch");
      Run ("cat", [U ("q-f2.patch"), U ("q-f1.patch")], "q-21.patch");
      Run ("cat", [U ("q-f1.patch"), U ("q-f2.patch"), U ("q-f3.patch")], "q-123.patch");
      Run ("cat", [U ("q-f3.patch"), U ("q-f2.patch"), U ("q-f1.patch")], "q-321.patch");
      --  The same change sitting at a different line number: patch-id ignores line
      --  numbers, so this must hash the same as the shallow one.
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("big.txt")], Output => "q-deep.patch");
      --  Structural changes that carry no hunk at all, and the no-newline marker.
      Git ([U ("diff"), U ("-M"), U ("base"), U ("tip"), U ("--"), U ("r-old.txt"), U ("r-new.txt")],
           Output => "q-rename.patch");
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("m.dat")], Output => "q-mode.patch");
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("nl.txt")], Output => "q-nonl.patch");
      --  Binary, with and without the actual data. git refuses to apply the second
      --  form, so it separates "parsed the header" from "can reconstruct content".
      Git ([U ("diff"), U ("--binary"), U ("base"), U ("tip"), U ("--"), U ("bin.dat")], Output => "q-bin.patch");
      Git ([U ("diff"), U ("base"), U ("tip"), U ("--"), U ("bin.dat")], Output => "q-binhdr.patch");
      --  A full-tree patch and its reverse, both in the direction that applies to
      --  the current worktree.
      Git ([U ("diff"), U ("tip"), U ("base")], Output => "q-rev-all.patch");
      Git ([U ("diff"), U ("base"), U ("tip")], Output => "q-fwd-all.patch");
      --  Context-free and extra-context variants of one change.
      Git ([U ("diff"), U ("-U0"), U ("base"), U ("tip"), U ("--"), U ("f1.txt")], Output => "q-u0.patch");
      Git ([U ("diff"), U ("-U5"), U ("base"), U ("tip"), U ("--"), U ("f1.txt")], Output => "q-u5.patch");
      --  A patch whose header names a file that does not exist.
      Write ("q-ghost.patch", "diff --git a/ghost.txt b/ghost.txt" & LF & "--- a/ghost.txt" & LF & "+++ b/ghost.txt" &
           LF & "@@ -1 +1 @@" & LF & "-old" & LF & "+new" & LF);
      --  A patch with an intact header but a hunk count that lies about its size.
      Write ("q-miscount.patch", "diff --git a/f1.txt b/f1.txt" & LF & "--- a/f1.txt" & LF & "+++ b/f1.txt" & LF &
           "@@ -1,9 +1,9 @@" & LF & " f1 a" & LF & "-f1 b" & LF & "+f1 B" & LF);
      --  Mail-formatted input: apply must skip the message body and use the diff.
      Write ("q-mail.patch", "From 1234 Mon Sep 17 00:00:00 2001" & LF & "From: T <t@e>" & LF &
           "Subject: [PATCH] tweak" & LF & LF & "body text" & LF & "---" & LF);
      Append_File ("q-f1.patch", "q-mail.patch");
   end Make_Diffplumb2;

   procedure Make_Grepclean is
   begin
      --  Tracked and untracked content above, at and below sub/, plus ignored files,
      --  so a run from sub/ has something to include, exclude and scope away.
      D.Create_Path ("sub/deep");
      Write ("root.txt", "alpha match" & LF & "plain" & LF);
      Write ("sub/nested.txt", "beta match" & LF);
      Write ("sub/deep/deeper.txt", "gamma match" & LF);
      Write (".gitignore", "*.log" & LF);
      Save ("base");
      Write ("root-untracked.txt", "untracked match" & LF);
      Write ("sub/untracked.txt", "untracked match" & LF);
      Write ("sub/deep/deep-untracked.txt", "deep untracked" & LF);
      Write ("sub/skip.log", "ign" & LF);
      Write ("skip.log", "ign" & LF);
   end Make_Grepclean;

   procedure Make_Histinspect is
   begin
      --  A history for the inspection commands: several distinct authors so shortlog
      --  has something to group and sort, a merge so --no-merges/--merges and the
      --  merge-commit rendering of `show` are exercised, tags so name resolution is
      --  involved, and a handful of checkouts so the HEAD reflog has more than one
      --  kind of entry in it.
      --  Every commit gets its own increasing timestamp. The harness pins one date
      --  for all commits, which would turn any date-ordered or date-formatted output
      --  into a tie-break artifact rather than a behaviour worth matching.
      Write ("a.txt", "a" & LF);
      Save ("c1 add a", 10, "Alice");
      Write ("b.txt", "b" & LF);
      D.Create_Path ("sub");
      Write ("sub/n.txt", "n" & LF);
      Save ("c2 add b and sub", 20, "Bob");
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "side" & LF);
      Save ("c3 side adds s", 30, "Alice");
      Write ("s.txt", "more" & LF, Add => True);
      Save ("c4 side edits s", 40, "Carol");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c5 main edits a", 50, "Alice");
      Git ([U ("merge"), U ("-q"), U ("--no-ff"), U ("-m"), U ("c6 merge side"), U ("side")], Seconds => 60,
           Author => "Bob");
      Write ("a.txt", "a3" & LF, Add => True);
      Git ([U ("rm"), U ("-q"), U ("--cached"), U ("sub/n.txt")]);
      D.Delete_File ("sub/n.txt");
      Save ("c7 main edits a, drops sub", 70, "Carol");
      Git ([U ("tag"), U ("-a"), U ("v2"), U ("-m"), U ("release two")]);
   end Make_Histinspect;

   procedure Make_Histinspect2 is
   begin
      --  Two branches that diverged from a common base, which is the shape the
      --  range/patch commands are actually about: merge-base has a non-trivial
      --  answer, format-patch has a series to emit, and range-diff has two versions
      --  of the "same" series to line up against each other.
      --  `topic` and `rebased` are the same three logical changes, but `rebased`
      --  sits on a later base and has one commit whose content was amended, so a
      --  correct range-diff must report one unchanged pair, one changed pair and
      --  the offset. `orphan` shares no history at all, so merge-base has an empty
      --  answer to give.
      Write ("base.txt", "base" & LF);
      Save ("b1 base", 10, "Alice");
      Write ("base.txt", "base2" & LF, Add => True);
      Save ("b2 base grows", 20, "Alice");
      Git ([U ("tag"), U ("base")]);

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("topic")]);
      Write ("f1.txt", "one" & LF);
      Save ("t1 add f1", 30, "Bob");
      Write ("f2.txt", "two" & LF);
      Save ("t2 add f2", 40, "Bob");
      Write ("f1.txt", "three" & LF, Add => True);
      Save ("t3 extend f1", 50, "Carol");

      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("base.txt", "base3" & LF, Add => True);
      Save ("b3 base moves on", 60, "Alice");

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("rebased"), U ("main")]);
      Write ("f1.txt", "one" & LF);
      Save ("t1 add f1", 70, "Bob");
      Write ("f2.txt", "two" & LF);
      Save ("t2 add f2", 80, "Bob");
      Write ("f1.txt", "THREE" & LF, Add => True);
      Save ("t3 extend f1", 90, "Carol");

      Git ([U ("checkout"), U ("-q"), U ("--orphan"), U ("orphan")]);
      Git ([U ("rm"), U ("-qrf"), U (".")]);
      Write ("o.txt", "lonely" & LF);
      Save ("o1 unrelated root", 100, "Dave");

      Git ([U ("checkout"), U ("-q"), U ("main")]);
   end Make_Histinspect2;

   procedure Make_Histtools is
   begin
      --  A history for the history-rewriting and annotation commands.
      --  Shape:
      --    * a long linear main (c1..c9) so `bisect` has room to halve more than once
      --      and so its "N revisions left / roughly M steps" arithmetic is exercised;
      --    * a regression introduced at c6 (flag.txt flips ok -> bug) so a `bisect run`
      --      probe has a real, single answer to find;
      --    * a side branch forked at c3 whose first commit was also cherry-picked onto
      --      main, so `cherry` has both an equivalent (-) and a new (+) commit to
      --      classify rather than only one of the two;
      --    * annotated and lightweight tags plus two extra branches, so `name-rev` has
      --      to choose between several candidate names for the same commit;
      --    * notes already attached to two commits, and one note in a non-default
      --      notes ref, so `notes list/show/copy/remove/prune` have prior state to act
      --      on instead of only ever starting from empty;
      --    * one `replace` ref already installed so `replace -l`/`-d` are probed
      --      against an existing mapping. It grafts a side commit, not a main one, so
      --      it cannot perturb every other case's view of main.
      --  Every commit gets its own increasing timestamp, seeded from the date the
      --  harness pins, so commit ids stay reproducible across the two runs while the
      --  history is still strictly ordered. That matters more here than elsewhere:
      --  `notes` and `filter-branch` write new objects derived from these commits, so
      --  any drift in a commit id would surface as a spurious diff.
      Write ("flag.txt", "ok" & LF);
      Write ("a.txt", "1" & LF);
      Save ("c1 base", 10);
      Write ("a.txt", "2" & LF, Add => True);
      Save ("c2 grow a", 20);
      Git ([U ("tag"), U ("v1")]);
      Write ("a.txt", "3" & LF, Add => True);
      Save ("c3 grow a again", 30);

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "s1" & LF);
      Save ("s1 side adds s", 100);
      Git ([U ("branch"), U ("s1only")]);
      Write ("s.txt", "s2" & LF, Add => True);
      Save ("s2 side edits s", 110);
      Git ([U ("checkout"), U ("-q"), U ("main")]);

      Write ("a.txt", "4" & LF, Add => True);
      Save ("c4 grow a once more", 40);
      Write ("a.txt", "5" & LF, Add => True);
      Save ("c5 still ok", 50);
      Write ("flag.txt", "bug" & LF);
      Save ("c6 introduces the bug", 60);
      Git ([U ("branch"), U ("feature")]);
      Write ("a.txt", "7" & LF, Add => True);
      Save ("c7 after the bug", 70);
      --  Cherry-pick only the first side commit, so `cherry side` must report s1 as
      --  already applied (-) and s2 as still missing (+).
      Git ([U ("cherry-pick"), U ("s1only")], Seconds => 80);
      Write ("a.txt", "9" & LF, Add => True);
      Save ("c9 tip", 90);
      Git ([U ("tag"), U ("-a"), U ("v2"), U ("-m"), U ("release two")]);

      --  Notes in the default ref on two commits, plus one in a second notes ref, so
      --  the default ref and --ref can be told apart.
      Git ([U ("notes"), U ("add"), U ("-m"), U ("note on tip"), U ("main")]);
      Git ([U ("notes"), U ("add"), U ("-m"), U ("note on c6"), U ("feature")]);
      Git ([U ("notes"), U ("--ref=review"), U ("add"), U ("-m"), U ("reviewed"), U ("main~2")]);

      Git ([U ("replace"), U ("--graft"), U ("side"), U ("v1")]);

      --  An untracked, executable probe for `bisect run`. Untracked so it survives
      --  every checkout bisect performs, and silent so only bisect's own output is
      --  compared.
      Fixture_Programs.Install ("probe", Fixture_Programs.Probe);
      Fixture_Programs.Install (".git/change-message", Fixture_Programs.Change_Message, "c9");
   end Make_Histtools;

   procedure Make_Histtools2 is
   begin
      --  The same history as histtools, but left PAUSED in the middle of a bisect.
      --  `bisect` is stateful across invocations and every case in the harness gets a
      --  pristine clone, so a multi-step bisect cannot be written as consecutive case
      --  lines. The paused state is therefore built here with real git -- `git bisect
      --  start main v1` marks c9 bad and c2 good and checks out the midpoint c5 --
      --  and each case probes exactly one step taken from that point.
      --  `bisect log` is captured to an untracked file so `bisect replay` has a real
      --  transcript to consume without a second command in the case line.
      Make_Histtools;
      Git ([U ("bisect"), U ("start"), U ("main"), U ("v1")]);
      Git ([U ("bisect"), U ("log")], Output => "bisect-transcript.txt");
   end Make_Histtools2;

   procedure Make_Histtools3 is
   begin
      --  A repository whose rr-cache is already populated AND which is sitting in an
      --  unresolved conflict, because `rerere` has nothing to report in either state
      --  alone: `clear`/`gc`/`forget` need a recorded resolution to act on, while
      --  `status`/`diff`/`remaining` need a conflict that is live right now.
      --  Two independent conflicts are staged:
      --    1. g.txt conflicts, is resolved by hand and committed -- that records a
      --       preimage AND a postimage in .git/rr-cache;
      --    2. f.txt then conflicts on a second merge and is deliberately left
      --       unresolved, so the working tree still has conflict markers and an entry
      --       with no postimage.
      Git ([U ("config"), U ("rerere.enabled"), U ("true")]);
      Write ("g.txt", "g base" & LF);
      Write ("f.txt", "f base" & LF);
      Save ("base");

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("topic1")]);
      Write ("g.txt", "g topic" & LF);
      Save ("topic1 edits g");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("g.txt", "g main" & LF);
      Save ("main edits g");
      Conflict ([U ("merge"), U ("topic1")], "g.txt");
      Write ("g.txt", "g merged by hand" & LF);
      Git ([U ("add"), U ("g.txt")]);
      Git ([U ("commit"), U ("-qm"), U ("merge topic1 resolved")]);

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("topic2"), U ("main~1")]);
      Write ("f.txt", "f topic" & LF);
      Save ("topic2 edits f");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("f.txt", "f main" & LF);
      Save ("main edits f");
      --  Left conflicted on purpose: this is the state every case starts from.
      Conflict ([U ("merge"), U ("topic2")], "f.txt");
   end Make_Histtools3;

   procedure Make_Impexp is
   begin
      --  A repository for the import/export and object-construction plumbing:
      --  `am`, `fast-export`, `fast-import`, `mktag`, `commit-tree` and `diff-pairs`.
      --  Shape:
      --    * three linear commits on main that add, modify, rename and delete files,
      --      so every raw-diff status letter (A, M, D, R) is reachable and a rename is
      --      present for the rename-detecting modes of fast-export and diff-pairs;
      --    * a `feature` branch forked at the first commit, exported as a mailbox, so
      --      `am` has real format-patch input that applies cleanly to a branch that
      --      never saw those commits;
      --    * a second, deliberately non-applying mailbox, so the failure path of `am`
      --      is reached without needing a second fixture;
      --    * an annotated tag, a lightweight tag and a tag of a blob, because
      --      fast-export handles each differently and mktag has to be checked against
      --      a payload real git accepts;
      --    * a binary file and an executable, so the fast-* streams carry a mode
      --      change and a non-text blob rather than only ASCII.
      --  Every commit gets its own increasing timestamp seeded from the date the
      --  harness pins, so ids stay reproducible across the two runs while the history
      --  stays strictly ordered -- fast-export writes those dates into its stream and
      --  commit-tree hashes them, so any drift would show up as a spurious diff.

      Write ("a.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF);
      Write ("b.txt", "base" & LF);
      D.Create_Path ("sub");
      Write ("sub/nested.txt", "nested" & LF);
      Write ("run.dat", "mode fixture" & LF);
      Run ("chmod", [U ("+x"), U ("run.dat")]);
      Write ("blob.bin", "bin" & NUL & ASCII.SOH & ASCII.STX & "data" & LF);
      Save ("first commit", 0);

      Write ("a.txt", "l1" & LF & "l2 changed" & LF & "l3" & LF & "l4" & LF & "l5" & LF);
      Write ("added.txt", "added" & LF);
      Save ("second commit", 60);

      --  A rename plus a delete plus a mode change in one commit: -M has something to
      --  find, and the raw output carries three different status letters at once.
      Git ([U ("mv"), U ("sub/nested.txt"), U ("sub/renamed.txt")]);
      Git ([U ("rm"), U ("-q"), U ("b.txt")]);
      Run ("chmod", [U ("-x"), U ("run.dat")]);
      Git ([U ("add"), U ("run.dat")]);
      Save ("third commit", 120);

      Git ([U ("tag"), U ("-a"), U ("v1"), U ("-m"), U ("annotated tag"), U ("HEAD")]);
      Git ([U ("tag"), U ("lightweight"), U ("HEAD^")]);
      --  A tag that does not point at a commit at all: fast-export has to either skip
      --  it or rewrite it, and it is a second shape for cat-file/mktag round-trips.
      Git ([U ("tag"), U ("-a"), U ("blobtag"), U ("-m"), U ("tag of a blob"), U ("HEAD:a.txt")]);

      --  `feature` forks at the first commit, so its patches apply to a branch that
      --  has none of them. It is exported and then deleted; only the mailbox is left.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("feature"), U ("HEAD~2")]);
      Write ("a.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF & "l6" & LF);
      Write ("f.txt", "feature" & LF);
      Git ([U ("add"), U ("a.txt"), U ("f.txt")]);
      Commit ("feature one", 200);
      Write ("a.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF & "l6" & LF & "l7" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("feature two", 260);
      Git ([U ("format-patch"), U ("-q"), U ("--stdout"), U ("--no-signature"), U ("main~2..feature")],
           Output => "patches.mbox");
      Git ([U ("format-patch"), U ("-q"), U ("--stdout"), U ("--no-signature"), U ("-1"), U ("feature~1")],
           Output => "one.mbox");
      Git ([U ("format-patch"), U ("-q"), U ("--stdout"), U ("--no-signature"), U ("-1"),
           U ("--subject-prefix=PATCH v2"), U ("feature")], Output => "two.mbox");

      --  A mailbox whose patch was made against content main never had, so the hunk
      --  context cannot match and `am` must fail rather than apply it.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("divergent"), U ("main~2")]);
      Write ("a.txt", "X1" & LF & "X2" & LF & "X3" & LF & "X4" & LF & "X5" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("divergent base", 300);
      Write ("a.txt", "X1" & LF & "X2" & LF & "X3 conflicting" & LF & "X4" & LF & "X5" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("divergent change", 360);
      Git ([U ("format-patch"), U ("-q"), U ("--stdout"), U ("--no-signature"), U ("-1"), U ("divergent")],
           Output => "conflict.mbox");

      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Git ([U ("branch"), U ("-q"), U ("-D"), U ("feature"), U ("divergent")]);

      --  A mail that is not a patch at all, and a file that is not a mailbox.
      Write ("empty.mbox", "From 0000000000000000000000000000000000000000 Mon Sep 17 00:00:00 2001" & LF &
           "From: T <t@e>" & LF & "Date: Tue, 14 Nov 2023 22:13:20 +0000" & LF &
           "Subject: [PATCH] empty commit by mail" & LF & LF & "A patchless mail still describes a commit." & LF &
           "-- " & LF & "2.0" & LF);
      Write ("notamailbox.txt", "this is not a mailbox at all" & LF);

      --  diff-pairs reads the NUL-terminated raw pairs that diff-tree writes, so the
      --  fixture records the real thing rather than a hand-written approximation.
      Git ([U ("diff-tree"), U ("-r"), U ("-z"), U ("--raw"), U ("HEAD^"), U ("HEAD")], Output => "pairs.z");
      Git ([U ("diff-tree"), U ("-r"), U ("-z"), U ("--raw"), U ("-M"), U ("HEAD^"), U ("HEAD")],
           Output => "pairs-rename.z");
      Git ([U ("diff-tree"), U ("-r"), U ("-z"), U ("--raw"), U ("HEAD~2"), U ("HEAD")], Output => "pairs-two.z");
      Git ([U ("diff-tree"), U ("-r"), U ("-z"), U ("--raw"), U ("--root"), U ("HEAD~2")], Output => "pairs-root.z");
      Write ("pairs-null.z",
           ":100644 100644 0000000000000000000000000000000000000000 0000000000000000000000000000000000000000 M" & NUL &
           "a.txt" & NUL);
      Write ("pairs-bad.z", "not a pair at all" & LF);

      --  The canonical payload is taken from a tag real git wrote, so an accepted
      --  payload is known-good and each rejected one differs from it in exactly one
      --  way.
      Git ([U ("cat-file"), U ("tag"), U ("v1")], Output => "tag-ok.txt");
      Replace_Line ("tag-ok.txt", "type commit", "type blob", "tag-badtype.txt");
      Replace_Line ("tag-ok.txt", "tag v1", "tag v2", "tag-rename.txt");
      Run ("head", [U ("-4"), U ("tag-ok.txt")], "tag-nomessage.txt");
      Run ("grep", [U ("-v"), U ("^tagger "), U ("tag-ok.txt")], "tag-notagger.txt");
      Replace_Line ("tag-ok.txt", "object ", "object 1111111111111111111111111111111111111111", "tag-missing.txt");
      Replace_Line ("tag-ok.txt", "object ", "object nothexatall", "tag-badobject.txt");
      Git ([U ("cat-file"), U ("tag"), U ("blobtag")], Output => "tag-blob.txt");

      --  One stream that uses the commands a real exporter emits: inline blobs, marked
      --  blobs, a merge, a delete, a copy, a rename, a lightweight ref reset and an
      --  annotated tag.
      Write ("import.fi", "blob" & LF & "mark :1" & LF & "data 5" & LF & "imp1" & LF & LF &
           "commit refs/heads/imported" & LF & "mark :2" & LF & "author T <t@e> 1700001000 +0000" & LF &
           "committer T <t@e> 1700001000 +0000" & LF & "data 15" & LF & "imported first" & LF & "M 100644 :1 i.txt" &
           LF & "M 100755 inline i.dat" & LF & "data 10" & LF & "mode data" & LF & LF & "commit refs/heads/imported" &
           LF & "mark :3" & LF & "author T <t@e> 1700001060 +0000" & LF & "committer T <t@e> 1700001060 +0000" & LF &
           "data 16" & LF & "imported second" & LF & "from :2" & LF & "M 100644 inline i.txt" & LF & "data 5" & LF &
           "imp2" & LF & "C i.txt copy.txt" & LF & "D i.dat" & LF & "R copy.txt moved.txt" & LF & LF &
           "commit refs/heads/imported-side" & LF & "mark :4" & LF & "author T <t@e> 1700001080 +0000" & LF &
           "committer T <t@e> 1700001080 +0000" & LF & "data 14" & LF & "imported side" & LF & "from :2" & LF &
           "M 100644 inline s.txt" & LF & "data 5" & LF & "side" & LF & LF & "commit refs/heads/imported" & LF &
           "mark :5" & LF & "author T <t@e> 1700001100 +0000" & LF & "committer T <t@e> 1700001100 +0000" & LF &
           "data 15" & LF & "imported merge" & LF & "from :3" & LF & "merge :4" & LF & "M 100644 inline s.txt" & LF &
           "data 5" & LF & "side" & LF & LF & "tag imported-tag" & LF & "from :5" & LF &
           "tagger T <t@e> 1700001120 +0000" & LF & "data 11" & LF & "import tag" & LF & LF &
           "reset refs/heads/imported-alias" & LF & "from :2" & LF & LF);

      --  A stream that grows the existing history instead of starting a new root, so
      --  the importer has to resolve a real commit id rather than only its own marks.
      Write ("ontop.fi", "commit refs/heads/ontop" & LF & "author T <t@e> 1700002000 +0000" & LF &
           "committer T <t@e> 1700002000 +0000" & LF & "data 7" & LF & "on top" & LF & "from refs/heads/main^0" & LF &
           "M 100644 inline ontop.txt" & LF & "data 4" & LF & "new" & LF & "D added.txt" & LF & LF);

      --  A stream that is malformed in a way the importer must reject: it names a mark
      --  that was never set.
      Write ("broken.fi", "commit refs/heads/broken" & LF & "committer T <t@e> 1700002000 +0000" & LF & "data 4" & LF &
           "bad" & LF & "M 100644 :99 missing.txt" & LF & LF);
      Write ("notastream.fi", "this is not a stream" & LF);
   end Make_Impexp;

   procedure Make_Impexp2 is
   begin
      --  in progress.
      --  The recovery half of `am` (--abort, --skip, --continue, --quit,
      --  --show-current-patch) can only be reached when .git/rebase-apply already
      --  exists, and a fixture that is clean at case time can never get there. Real
      --  git builds the state here, so the cases additionally check that our
      --  implementation can read the on-disk am state git itself writes -- not just
      --  state it produced for itself.

      Write ("a.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF);
      Write ("b.txt", "base" & LF);
      Save ("first commit", 0);

      Write ("a.txt", "l1" & LF & "l2 changed" & LF & "l3" & LF & "l4" & LF & "l5" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("second commit", 60);

      --  Two patches against content main never had: the first cannot apply, so `am`
      --  stops on it with the second still queued. That is what makes --skip and
      --  --continue different from --abort here.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("divergent"), U ("main^")]);
      Write ("a.txt", "X1" & LF & "X2" & LF & "X3" & LF & "X4" & LF & "X5" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("divergent base", 300);
      Write ("a.txt", "X1" & LF & "X2" & LF & "X3 conflicting" & LF & "X4" & LF & "X5" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("divergent one", 360);
      Write ("a.txt", "X1" & LF & "X2" & LF & "X3 conflicting" & LF & "X4" & LF & "X5" & LF & "X6" & LF);
      Git ([U ("add"), U ("a.txt")]);
      Commit ("divergent two", 420);
      Git ([U ("format-patch"), U ("-q"), U ("--stdout"), U ("--no-signature"), U ("-2"), U ("divergent")],
           Output => "conflict.mbox");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Git ([U ("branch"), U ("-q"), U ("-D"), U ("divergent")]);

      --  Leave the failure in place. `am` exits non-zero here, so the fixture must
      --  not let that abort the rest of it.
      Conflict ([U ("am"), U ("conflict.mbox")], "");

      --  Stage a resolution of the patch that failed, so --continue has something
      --  valid to finish with rather than only ever refusing. --abort, --skip and
      --  --quit are unaffected by it: they never look at the staged content.
      Write ("a.txt", "l1" & LF & "l2 changed" & LF & "l3 conflicting" & LF & "l4" & LF & "l5" & LF);
      Git ([U ("add"), U ("a.txt")]);
   end Make_Impexp2;

   procedure Make_Logmsg is
   begin
      --  Commit messages with real bodies: a subject alone, a subject with a
      --  blank-separated body, a body with an internal blank line, and a multi-line
      --  subject with no blank line after it (which git folds into one subject line).
      --  Plus a merge, so the full-format graph draws its header, folded/whole message
      --  and connector rows. This is the coverage single-line-message fixtures miss:
      --  `log` must show the whole message (not just the subject), blank body lines
      --  carry git's 4-space indent, and `--oneline`/%s fold a multi-line subject.
      --  Dates increase per commit so date ordering is not a tie-break artifact.

      Write ("a.txt", "a" & LF);
      Git ([U ("add"), U ("-A")]);
      Write (".msg", "plain subject only" & LF);
      Git ([U ("commit"), U ("-q"), U ("-F"), U (".msg")], Seconds => 10);
      D.Delete_File (".msg");

      Write ("b.txt", "b" & LF);
      Git ([U ("add"), U ("-A")]);
      Write (".msg", "subject with a body" & LF & LF & "First paragraph of the body." & LF &
           "Still the first paragraph." & LF & LF & "A second paragraph after a blank line." & LF);
      Git ([U ("commit"), U ("-q"), U ("-F"), U (".msg")], Seconds => 20);
      D.Delete_File (".msg");

      Git ([U ("tag"), U ("v1")]);

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "s" & LF);
      Git ([U ("add"), U ("-A")]);
      Write (".msg", "a subject that spills" & LF & "onto a second line with no blank" & LF &
           "before the body starts" & LF & LF & "so the subject folds but the body does not." & LF);
      Git ([U ("commit"), U ("-q"), U ("-F"), U (".msg")], Seconds => 30);
      D.Delete_File (".msg");

      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a2" & LF, Add => True);
      Git ([U ("add"), U ("-A")]);
      Write (".msg", "main moves on" & LF);
      Git ([U ("commit"), U ("-q"), U ("-F"), U (".msg")], Seconds => 40);
      D.Delete_File (".msg");

      Git ([U ("merge"), U ("-q"), U ("--no-ff"), U ("side"), U ("-m"), U ("Merge side into main" & LF & LF &
           "Bringing the side branch back with its" & LF & "folded work.")], Seconds => 50, Author => "T");

      --  A note so the notes-suppression rule is exercised: the default format shows
      --  it, but an explicit --pretty/--format hides it unless --notes is given.
      Git ([U ("notes"), U ("add"), U ("-m"), U ("a note on the merge")]);
   end Make_Logmsg;

   procedure Make_Maint is
   begin
      --  A repository that gives every maintenance command something to chew on: a
      --  real pack, a commit graph with depth, an annotated tag, and objects that are
      --  genuinely unreachable so gc/prune/fsck have to agree on what is garbage.
      for I in 1 .. 3 loop
         Write ("f" & Img (I) & ".txt", "f" & Img (I) & LF);
         Save ("c" & Img (I));
      end loop;
      Git ([U ("tag"), U ("-a"), U ("v1"), U ("-m"), U ("tag one")]);
      Git ([U ("branch"), U ("side")]);

      --  A commit whose branch is then deleted. The reflog would still make it
      --  reachable, so expire the reflog: fsck/prune/gc must treat it as garbage.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("gone")]);
      Write ("orphan.txt", "orphan" & LF);
      Git ([U ("add"), U ("orphan.txt")]);
      Git ([U ("commit"), U ("-qm"), U ("orphan")]);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Git ([U ("branch"), U ("-qD"), U ("gone")]);
      Git ([U ("reflog"), U ("expire"), U ("--expire=now"), U ("--expire-unreachable=now"), U ("--all")]);

      --  Pack everything reachable with real git, so both sides start from a
      --  byte-identical pack and `verify-pack` cases compare like for like. The
      --  unreachable objects above stay loose, which is what prune/gc must find.
      Git ([U ("repack"), U ("-q"), U ("-a"), U ("-d")]);

      --  One more loose unreachable blob, written after the repack so nothing can
      --  absorb it into a pack.
      Write (".git/loose-input", "dangling" & LF);
      Git ([U ("hash-object"), U ("-w"), U ("--no-filters"), U (".git/loose-input")]);
      D.Delete_File (".git/loose-input");
   end Make_Maint;

   procedure Make_Maint2 is
   begin
      --  A loose-only repository: nothing has ever been packed. Several maintenance
      --  commands are only meaningful once a pack exists, and this is the shape that
      --  exposes how they fail (or refuse) when there is none.
      for I in 1 .. 2 loop
         Write ("f" & Img (I) & ".txt", "f" & Img (I) & LF);
         Save ("c" & Img (I));
      end loop;
      Git ([U ("tag"), U ("light")]);
   end Make_Maint2;

   procedure Make_Merge is
   begin
      --  Two branches off one base, touching separate files, the same file in
      --  non-overlapping places, and the same lines -- the three outcomes a merge
      --  has to tell apart (clean, clean-by-hunk, conflict).
      Write ("both.txt", "base" & LF & "shared" & LF & "tail" & LF);
      Write ("ours-only.txt", "only" & LF);
      Save ("base");
      Git ([U ("branch"), U ("side")]);
      Write ("both.txt", "MAIN" & LF & "shared" & LF & "tail" & LF);
      Write ("main-only.txt", "main" & LF);
      Save ("main edit");
      Git ([U ("checkout"), U ("-q"), U ("side")]);
      Write ("both.txt", "base" & LF & "shared" & LF & "SIDE" & LF);
      Write ("side-only.txt", "side" & LF);
      Save ("side edit");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
   end Make_Merge;

   procedure Make_Mergeback is
   begin
      --  Fixture for the low-level merge STRATEGY backends (merge-recursive and
      --  friends), which take trees/commits positionally and act on the index and
      --  worktree rather than on a branch.
      --  Three heads diverge from one base so an octopus has something to chew on,
      --  and the base-to-side edits deliberately cover every class the backends
      --  disagree about: a clean same-file merge, a content conflict, an add/add, a
      --  modify/delete, a delete/delete and a rename (which `recursive` detects and
      --  `resolve` does not).
      --  `base`, `side` and `side2` are branches so a case can name them without
      --  embedding an object id; HEAD is left on main.

      Write ("c.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF & "l6" & LF & "l7" & LF & "l8" & LF);
      Write ("clean.txt", "a1" & LF & "a2" & LF & "a3" & LF & "a4" & LF & "a5" & LF & "a6" & LF & "a7" & LF & "a8" &
           LF);
      Write ("del.txt", "gone" & LF);
      Write ("modrm.txt", "mod" & LF);
      Write ("old.txt", "r1" & LF & "r2" & LF & "r3" & LF & "r4" & LF);
      D.Create_Path ("sub");
      Write ("sub/s.txt", "s1" & LF & "s2" & LF & "s3" & LF & "s4" & LF & "s5" & LF & "s6" & LF & "s7" & LF & "s8" &
           LF);

      --  Three standalone files for merge-file, which merges files on disk and never
      --  looks at history: m1 merges cleanly (the edits are far apart), m2 cannot
      --  (both sides rewrote the same line).
      Write ("m1.base", "m1" & LF & "m2" & LF & "m3" & LF & "m4" & LF & "m5" & LF & "m6" & LF & "m7" & LF & "m8" & LF);
      Write ("m1.our", "OUR" & LF & "m2" & LF & "m3" & LF & "m4" & LF & "m5" & LF & "m6" & LF & "m7" & LF & "m8" & LF);
      Write ("m1.their", "m1" & LF & "m2" & LF & "m3" & LF & "m4" & LF & "m5" & LF & "m6" & LF & "m7" & LF & "THEIR" &
           LF);
      Write ("m2.base", "p1" & LF & "p2" & LF & "p3" & LF & "p4" & LF);
      Write ("m2.our", "p1" & LF & "OUR" & LF & "p3" & LF & "p4" & LF);
      Write ("m2.their", "p1" & LF & "THEIR" & LF & "p3" & LF & "p4" & LF);

      Save ("base");
      Git ([U ("branch"), U ("base")]);
      Git ([U ("branch"), U ("side")]);
      Git ([U ("branch"), U ("side2")]);
      Git ([U ("branch"), U ("side3")]);

      --  main: edits c.txt line 5, the top of clean.txt, deletes del.txt, modifies
      --  modrm.txt, edits the file side renames, and adds both.txt.
      Write ("c.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "MAIN" & LF & "l6" & LF & "l7" & LF & "l8" & LF);
      Write ("clean.txt", "MAIN" & LF & "a2" & LF & "a3" & LF & "a4" & LF & "a5" & LF & "a6" & LF & "a7" & LF & "a8" &
           LF);
      D.Delete_File ("del.txt");
      Write ("modrm.txt", "mod-main" & LF);
      Write ("old.txt", "r1" & LF & "r2" & LF & "R3-main" & LF & "r4" & LF);
      Write ("both.txt", "main adds this" & LF);
      Write ("sub/s.txt", "s1" & LF & "S2-main" & LF & "s3" & LF & "s4" & LF & "s5" & LF & "s6" & LF & "s7" & LF &
           "s8" & LF);
      Save ("main edit");

      Git ([U ("checkout"), U ("-q"), U ("side")]);
      Write ("c.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "SIDE" & LF & "l6" & LF & "l7" & LF & "l8" & LF);
      Write ("clean.txt", "a1" & LF & "a2" & LF & "a3" & LF & "a4" & LF & "a5" & LF & "a6" & LF & "a7" & LF & "SIDE" &
           LF);
      D.Delete_File ("del.txt");
      D.Delete_File ("modrm.txt");
      Git ([U ("mv"), U ("old.txt"), U ("new.txt")]);
      Write ("both.txt", "side adds this" & LF);
      Save ("side edit");

      --  side2 and side3 touch only their own files, so an octopus of main+side2+side3
      --  is clean while any octopus pulling in `side` is not.
      Git ([U ("checkout"), U ("-q"), U ("side2")]);
      Write ("oct.txt", "o1" & LF & "o2" & LF);
      Save ("side2 edit");

      Git ([U ("checkout"), U ("-q"), U ("side3")]);
      Write ("oct3.txt", "q1" & LF & "q2" & LF);
      Write ("sub/s.txt", "s1" & LF & "s2" & LF & "s3" & LF & "s4" & LF & "s5" & LF & "s6" & LF & "S7-side3" & LF &
           "s8" & LF);
      Save ("side3 edit");

      Git ([U ("checkout"), U ("-q"), U ("main")]);
   end Make_Mergeback;

   procedure Make_Mergeback2 is
   begin
      --  Fixture for `merge-index` and `merge-one-file`, which do not merge histories:
      --  they merge the stages that are ALREADY in the index. So the fixture leaves
      --  the index unmerged, via a three-way `read-tree`, and the cases pick it up
      --  from there.
      --  The paths cover every stage shape merge-one-file switches on: all three
      --  stages present (content merge, clean and conflicting), stage 1 missing
      --  (add/add), stage 3 missing (modify/delete), stage 2 missing (delete/modify),
      --  and a mode change.

      Write ("c.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF & "l6" & LF & "l7" & LF & "l8" & LF);
      Write ("clean.txt", "a1" & LF & "a2" & LF & "a3" & LF & "a4" & LF & "a5" & LF & "a6" & LF & "a7" & LF & "a8" &
           LF);
      Write ("modrm.txt", "mod" & LF);
      Write ("rmmod.txt", "rmmod" & LF);
      Write ("same.txt", "same" & LF);
      Write ("x.dat", "mode fixture" & LF);
      Save ("base");
      Git ([U ("branch"), U ("base")]);

      Write ("c.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "MAIN" & LF & "l6" & LF & "l7" & LF & "l8" & LF);
      Write ("clean.txt", "MAIN" & LF & "a2" & LF & "a3" & LF & "a4" & LF & "a5" & LF & "a6" & LF & "a7" & LF & "a8" &
           LF);
      Write ("modrm.txt", "mod-main" & LF);
      D.Delete_File ("rmmod.txt");
      Write ("both.txt", "main adds this" & LF);
      Run ("chmod", [U ("+x"), U ("x.dat")]);
      Save ("main edit");

      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side"), U ("base")]);
      Write ("c.txt", "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "SIDE" & LF & "l6" & LF & "l7" & LF & "l8" & LF);
      Write ("clean.txt", "a1" & LF & "a2" & LF & "a3" & LF & "a4" & LF & "a5" & LF & "a6" & LF & "a7" & LF & "SIDE" &
           LF);
      D.Delete_File ("modrm.txt");
      Write ("rmmod.txt", "rmmod-side" & LF);
      Write ("both.txt", "side adds this" & LF);
      Save ("side edit");

      Git ([U ("checkout"), U ("-q"), U ("main")]);
      --  Leave the index unmerged: stages 1/2/3 populated straight from the trees,
      --  with no attempt to resolve anything. This is exactly the state `git merge`
      --  hands to a merge program.
      Git ([U ("read-tree"), U ("-m"), U ("base"), U ("main"), U ("side")]);
   end Make_Mergeback2;

   procedure Make_Mergeconflict is
   begin
      --  Both sides rewrite the same line, so the merge must conflict, alongside a
      --  file only one side touched, which must still merge cleanly around it.
      Write ("c.txt", "base" & LF);
      Write ("clean.txt", "x" & LF);
      Save ("base");
      Git ([U ("branch"), U ("side")]);
      Write ("c.txt", "MAIN" & LF);
      Write ("clean.txt", "y" & LF);
      Save ("main edit");
      Git ([U ("checkout"), U ("-q"), U ("side")]);
      Write ("c.txt", "SIDE" & LF);
      Save ("side edit");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
   end Make_Mergeconflict;

   procedure Make_Multirepo is
   begin
      --  A superproject-to-be: linear history, a side branch, and three donor
      --  repositories that live inside the worktree but are ignored, so a case can
      --  name a local path as a "remote" without ever touching the network and
      --  without the donor showing up as untracked noise.
      --  The donors are inside the repo on purpose: the parity runner canonicalises the two
      --  fixture roots, so any absolute path it prints collapses to the same token.
      --  A donor at ../src would instead be a single directory SHARED by both sides.
      --  Every commit gets its own increasing timestamp so that ordering is a
      --  property of the history and not a tie-break on the harness's pinned date.

      --  git 2.38 refuses file:// and bare-path transports for submodule clones
      --  unless protocol.file.allow says otherwise. It is set globally because the
      --  clone runs as a child process in a different directory and so does not see
      --  the superproject's local config.
      Git ([U ("config"), U ("--global"), U ("protocol.file.allow"), U ("always")]);

      Write (".gitignore", "/.ext/" & LF & "/wt/" & LF);
      D.Create_Path ("dir");
      Write ("a.txt", "a" & LF);
      Write ("dir/b.txt", "b" & LF);
      Save ("c1 add files", 10);
      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c2 edit a", 20);
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "side" & LF);
      Save ("c3 side adds s", 30);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a3" & LF, Add => True);
      Save ("c4 edit a again", 40);

      --  Donor 1: two commits, a tag and a second branch, so subtree/submodule cases
      --  can name something other than the default branch.
      D.Create_Path (".ext/lib");
      D.Set_Directory (".ext/lib");
      Git ([U ("init"), U ("-q"), U ("-b"), U ("main"), U (".")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("config"), U ("user.name"), U ("T")]);
      D.Create_Path ("src");
      Write ("src/l.txt", "l1" & LF);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib c1")], Seconds => 100);
      Git ([U ("tag"), U ("lv1")]);
      Write ("src/l.txt", "l2" & LF, Add => True);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib c2")], Seconds => 110);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("lside")]);
      Write ("src/side.txt", "ls" & LF);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib side")], Seconds => 120);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      D.Set_Directory (Root);

      --  Donor 2: a single commit, used where two submodules must be distinguished.
      D.Create_Path (".ext/lib2");
      D.Set_Directory (".ext/lib2");
      Git ([U ("init"), U ("-q"), U ("-b"), U ("main"), U (".")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("config"), U ("user.name"), U ("T")]);
      Write ("m.txt", "m1" & LF);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib2 c1")], Seconds => 130);
      D.Set_Directory (Root);

      --  A bare repository to receive `subtree push` without a network.
      Git ([U ("init"), U ("-q"), U ("--bare"), U ("-b"), U ("main"), U (".ext/bare.git")]);

      --  Nothing in this suite may open an editor: a prompt would hang the harness.
      Git ([U ("config"), U ("core.editor"), U ("true")]);
   end Make_Multirepo;

   procedure Make_Multirepo2 is
   begin
      --  The same superproject after it has been wired up: two committed submodules
      --  (one checked out, one deinitialised), and three linked worktrees (one
      --  healthy, one locked, one whose directory has been deleted so `prune` has
      --  something to find). Every command under test therefore meets pre-existing
      --  multi-repo state rather than having to create it first, which keeps the
      --  cases free of the path nondeterminism that creating one would introduce.
      --  Everything is built with real git, so both sides of the harness start from
      --  byte-identical state. The submodule URLs in .gitmodules are RELATIVE on
      --  purpose: an absolute URL would differ between the two fixture roots and so
      --  would change the committed tree -- and with it every hash the cases print.
      Git ([U ("config"), U ("--global"), U ("protocol.file.allow"), U ("always")]);

      Write (".gitignore", "/.ext/" & LF & "/wt/" & LF);
      Write ("a.txt", "a" & LF);
      Save ("c1 add files", 10);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "side" & LF);
      Save ("c2 side adds s", 20);
      Git ([U ("checkout"), U ("-q"), U ("main")]);

      --  Donor repositories, ignored so they are not worktree noise. See
      D.Create_Path (".ext/lib");
      D.Set_Directory (".ext/lib");
      Git ([U ("init"), U ("-q"), U ("-b"), U ("main"), U (".")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("config"), U ("user.name"), U ("T")]);
      Write ("l.txt", "l1" & LF);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib c1")], Seconds => 100);
      Write ("l.txt", "l2" & LF, Add => True);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib c2")], Seconds => 110);
      D.Set_Directory (Root);
      D.Create_Path (".ext/lib2");
      D.Set_Directory (".ext/lib2");
      Git ([U ("init"), U ("-q"), U ("-b"), U ("main"), U (".")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("config"), U ("user.name"), U ("T")]);
      Write ("m.txt", "m1" & LF);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib2 c1")], Seconds => 130);
      D.Set_Directory (Root);

      --  Submodule `lib` stays checked out; submodule `opt` is registered in the
      --  tree but its working directory is emptied and its config entry dropped, so
      --  it is exactly the "not initialised" state that `status`/`init`/`update`
      --  have to distinguish.
      Git ([U ("-c"), U ("protocol.file.allow=always"), U ("submodule"), U ("add"), U ("-q"), U ("./.ext/lib"),
           U ("lib")]);
      Git ([U ("-c"), U ("protocol.file.allow=always"), U ("submodule"), U ("add"), U ("-q"), U ("./.ext/lib2"),
           U ("opt")]);
      Save ("c3 add submodules", 30);
      Git ([U ("submodule"), U ("deinit"), U ("-q"), U ("--force"), U ("opt")]);

      --  `lib` is left one commit BEHIND its recorded gitlink is not what we want --
      --  instead move its checkout one commit back, so `status` must report the
      --  "+<sha>" (checked-out commit differs from the index) case.
      Git ([U ("-C"), U ("lib"), U ("checkout"), U ("-q"), U ("HEAD~1")]);

      --  Three linked worktrees. They live inside the superproject so that the
      --  absolute paths `worktree list` prints fall under the fixture root and are
      --  canonicalised by the harness; an external path would leak the two distinct
      --  temporary directories into stdout.
      Git ([U ("worktree"), U ("add"), U ("-q"), U ("wt/live"), U ("side")]);
      Git ([U ("worktree"), U ("add"), U ("-q"), U ("--detach"), U ("wt/lockd"), U ("HEAD")]);
      Git ([U ("worktree"), U ("lock"), U ("wt/lockd")]);
      Git ([U ("worktree"), U ("add"), U ("-q"), U ("--detach"), U ("wt/gone"), U ("HEAD")]);
      D.Delete_Tree ("wt/gone");

      Git ([U ("config"), U ("core.editor"), U ("true")]);
      Fixture_Programs.Install (".git/report", Fixture_Programs.Submodule_Environment);
   end Make_Multirepo2;

   procedure Make_Multirepo3 is
   begin
      --  A repository that already CONTAINS a subtree: `vendor/` was grafted from
      --  the donor with a real `git subtree add`, both sides have moved on since,
      --  and the donor has a bare mirror to push into. Only in this shape do
      --  `subtree merge`, `pull`, `push` and `split --rejoin` have the merge base
      --  they need -- on a virgin repository they can only ever report failure, so
      --  the interesting half of the subtree surface is unreachable without it.
      Git ([U ("config"), U ("--global"), U ("protocol.file.allow"), U ("always")]);

      Write (".gitignore", "/.ext/" & LF & "/wt/" & LF);
      Write ("a.txt", "a" & LF);
      Save ("c1 add a", 10);

      D.Create_Path (".ext/lib");
      D.Set_Directory (".ext/lib");
      Git ([U ("init"), U ("-q"), U ("-b"), U ("main"), U (".")]);
      Git ([U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("config"), U ("user.name"), U ("T")]);
      Write ("l.txt", "l1" & LF);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib c1")], Seconds => 100);
      D.Set_Directory (Root);

      Git ([U ("subtree"), U ("add"), U ("-q"), U ("--prefix=vendor"), U ("./.ext/lib"), U ("main")]);

      --  The superproject edits the grafted content, so `split` has a local commit
      --  to replay and `push` has something to send.
      Write ("vendor/l.txt", "local" & LF, Add => True);
      Save ("c2 edit vendor locally", 50);

      --  The donor moves on independently, so `merge`/`pull` have something to
      --  bring in and cannot short-circuit to "Already up to date".
      D.Set_Directory (".ext/lib");
      Write ("l.txt", "l2" & LF, Add => True);
      Git ([U ("add"), U ("-A")]);
      Git ([U ("commit"), U ("-qm"), U ("lib c2")], Seconds => 160);
      D.Set_Directory (Root);

      --  A bare mirror of the donor to receive `subtree push` without a network.
      Git ([U ("clone"), U ("-q"), U ("--bare"), U (".ext/lib"), U (".ext/bare.git")]);

      Git ([U ("config"), U ("core.editor"), U ("true")]);
   end Make_Multirepo3;

   procedure Make_Output is
   begin
      --  Two commits and a second branch, so a switch, a detach and a stash all
      --  have somewhere to go.
      Write ("a.txt", "one" & LF);
      D.Create_Path ("sub");
      Write ("sub/nested.txt", "n" & LF);
      Save ("first");
      Write ("a.txt", "two" & LF);
      Save ("second");
      Git ([U ("branch"), U ("other")]);
      --  A stash carrying a tracked change plus an untracked file, so `stash show`
      --  (which shows only the tracked changes) has something to render, then a fresh
      --  dirty change so `stash push` still has something to save.
      Write ("a.txt", "stashed" & LF);
      Write ("u.txt", "untracked" & LF);
      Git ([U ("stash"), U ("push"), U ("-u"), U ("-q"), U ("-m"), U ("wip")]);
      Write ("a.txt", "dirty" & LF);
   end Make_Output;

   procedure Make_Pathmode is
   begin
      --  Path-limited history where one commit changes ONLY a file's mode (chmod +x,
      --  same blob). git's history simplification keeps such a commit for that path --
      --  a mode change is a change it shows -- so `log -- <path>` must not drop it.
      --  Also an unrelated file in a subdirectory, so a directory limit is exercised.
      --  Increasing timestamps keep the ids reproducible across the two runs.

      Write ("a.txt", "a" & LF);
      D.Create_Path ("sub");
      Write ("sub/b.txt", "b" & LF);
      Save ("c1 add a and sub/b", 10);

      Run ("chmod", [U ("+x"), U ("a.txt")]);
      Save ("c2 make a executable", 20);

      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c3 edit a content", 30);

      Write ("sub/b.txt", "b2" & LF, Add => True);
      Save ("c4 edit sub/b", 40);

      Run ("chmod", [U ("-x"), U ("a.txt")]);
      Save ("c5 drop a executable bit", 50);

      Git ([U ("mv"), U ("sub/b.txt"), U ("sub/renamed.txt")]);
      Save ("c6 rename sub/b to sub/renamed", 60);
   end Make_Pathmode;

   procedure Make_Plumbing is
   begin
      --  Object and index plumbing needs one of every object type, one of every index
      --  mode, and a repository where the same object is both packed and loose.
      --  Content is fixed so every object id used by the cases is reproducible; the
      --  harness pins the author and committer dates, so the commit and tag ids are
      --  stable too.
      Write ("hello.txt", "hello" & LF);
      Write ("multi.txt", "l1" & LF & "l2" & LF & "l3" & LF);
      Write ("empty.txt", "");
      D.Create_Path ("sub");
      Write ("sub/nested.txt", "nested" & LF);
      Write ("run.dat", "mode fixture" & LF);
      Run ("chmod", [U ("+x"), U ("run.dat")]);
      Run ("ln", [U ("-s"), U ("hello.txt"), U ("link.txt")]);
      Save ("first commit");

      --  A second commit gives cat-file and read-tree two different trees to move
      --  between, and makes hello.txt's two blobs distinguishable by id.
      Write ("hello.txt", "hello2" & LF);
      Write ("added.txt", "added" & LF);
      Save ("second commit");

      --  An annotated tag is the only way to reach cat-file's tag-object paths.
      Git ([U ("tag"), U ("-a"), U ("v1"), U ("-m"), U ("annotated tag"), U ("HEAD")]);
      Git ([U ("tag"), U ("lightweight"), U ("HEAD")]);

      --  Untracked file: something --add can add and --stdin can name.
      Write ("untracked.txt", "new" & LF);

      --  cat-file --batch / --batch-check: a blob, a tree, a commit, a tag, an
      --  abbreviated id, a rev expression, and one id that does not exist.
      Write ("objs.txt", "14be0d41c639d701e0fe23e835b5fe9524b4459d" & LF & Revision ("HEAD^{tree}") &
           LF & Revision ("HEAD") & LF & Revision ("v1") & LF &
           "14be0d4" & LF & "HEAD:sub/nested.txt" & LF & "0000000000000000000000000000000000000000" & LF);

      --  hash-object --stdin-paths / update-index --stdin / checkout-index --stdin.
      Write ("paths.txt", "hello.txt" & LF & "multi.txt" & LF & "sub/nested.txt" & LF);

      --  update-index --index-info: the plain form, an explicit stage, and a removal.
      Write ("info.txt", "100644 14be0d41c639d701e0fe23e835b5fe9524b4459d" & HT & "fromindexinfo.txt" & LF &
           "100755 " & Revision ("HEAD:run.dat") & HT & "fromindexinfo.dat" & LF);

      --  mktree: the canonical ls-tree form, the same entries out of order, an entry
      --  naming an object that does not exist, and the NUL-terminated form.
      Git ([U ("ls-tree"), U ("HEAD")], Output => "tree.txt");
      Run ("sort", [U ("-r"), U ("tree.txt")], "tree-unsorted.txt");
      Write ("tree-missing.txt", "100644 blob 1111111111111111111111111111111111111111" & HT & "ghost.txt" & LF);
      Git ([U ("ls-tree"), U ("-z"), U ("HEAD")], Output => "tree-z.bin");

      --  get-tar-commit-id: an archive of a commit, of a tag, and of a bare tree
      --  (which carries no commit id extended header at all).
      Git ([U ("archive"), U ("--format=tar"), U ("HEAD")], Output => "archive.tar");
      Git ([U ("archive"), U ("--format=tar"), U ("v1")], Output => "archive-tag.tar");
      Git ([U ("archive"), U ("--format=tar"), U ("HEAD^{tree}")], Output => "archive-tree.tar");

      --  repack without -d keeps every packed object's loose copy, which is the state
      --  count-objects reports as prune-packable and prune-packed exists to clean up.
      Git ([U ("repack"), U ("-a"), U ("-q")]);
      Copy_Index;
      --  One loose object that no pack contains, so prune-packed has something it must
      --  leave behind and count-objects has a non-zero remainder.
      Write (".git/loose-input", "dangling blob" & LF);
      Git ([U ("hash-object"), U ("-w"), U ("--no-filters"), U (".git/loose-input")]);
      D.Delete_File (".git/loose-input");
   end Make_Plumbing;

   procedure Make_Prefix is
   begin
      --  A tree with content above, at and below a subdirectory, so a run from sub/
      --  exercises pathspecs that stay inside it, reach above it, and escape to the
      --  repository root.
      D.Create_Path ("sub/deep");
      Write ("root.txt", "r" & LF);
      Write ("sub/nested.txt", "n" & LF);
      Write ("sub/deep/deeper.txt", "d" & LF);
      Save ("base");
      Write ("root.txt", "changed" & LF);
      Write ("sub/nested.txt", "changed" & LF);
      Write ("sub/untracked.txt", "u" & LF);
   end Make_Prefix;

   procedure Make_Rebase is
   begin
      --  A fork-heavy history for `rebase`.
      --  Shape:
      --    * a three-commit main (c1..c3) whose last commit edits a.txt, so a branch
      --      that also edits a.txt has a real content conflict rather than a
      --      tree-level one;
      --    * `topic`, forked at c1 and touching only its own file, so the clean
      --      fast-path can be told apart from every failure path;
      --    * `clash`, forked at the same commit but editing a.txt, so a rebase onto
      --      main stops mid-way and leaves a rebase in progress for --continue,
      --      --skip and --abort to act on;
      --    * `dup`, which carries a cherry-pick of a commit that is already on main,
      --      so rebase has to notice the duplicate and drop it instead of replaying
      --      it;
      --    * `empties`, holding a genuinely empty commit, which is the only thing
      --      --keep-empty / --no-empty differ about;
      --    * `squashy`, with a `fixup!` and a `squash!` naming its own first commit,
      --      which is the whole input to --autosquash;
      --    * `base` -> `feature`, a two-level fork so the three-argument
      --      `--onto <newbase> <upstream> <branch>` form has an upstream that is
      --      neither the new base nor the branch. Without that split, --onto is
      --      indistinguishable from a plain rebase.
      --  HEAD is left on `topic` so the single-argument form (`rebase main`), which
      --  is all `version` accepts, works without a preparatory checkout.
      --  Every commit gets its own increasing timestamp seeded from the date the
      --  harness pins, so the fixture commit ids are identical in the two clones and
      --  the ids rebase prints in its "could not apply" line can be compared.
      Write ("a.txt", "1" & LF);
      Save ("c1 base", 10);
      Write ("m.txt", "m" & LF);
      Save ("c2 main adds m", 20);
      Write ("a.txt", "1" & LF & "M" & LF);
      Save ("c3 main edits a", 30);

      --  Clean: touches nothing main touched.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("topic"), U ("main~2")]);
      Write ("t.txt", "t1" & LF);
      Save ("t1 topic adds t", 40);
      Write ("t.txt", "t2" & LF, Add => True);
      Save ("t2 topic edits t", 50);

      --  Conflicting: edits the same line of a.txt that c3 edited.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("clash"), U ("main~2")]);
      Write ("a.txt", "1" & LF & "X" & LF);
      Save ("x1 clash edits a", 60);

      --  Already applied: the first commit here is c2 replayed, so rebasing dup onto
      --  main must drop it and keep only d1.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("dup"), U ("main~2")]);
      Git ([U ("cherry-pick"), U ("main~1")], Seconds => 70);
      Write ("d.txt", "d" & LF);
      Save ("d1 dup adds d", 80);

      --  An empty commit, plus a non-empty one after it so the branch is not empty
      --  as a whole.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("empties"), U ("main~2")]);
      Git ([U ("commit"), U ("-q"), U ("--allow-empty"), U ("-m"), U ("e1 empty")], Seconds => 90);
      Write ("e.txt", "e" & LF);
      Save ("e2 empties adds e", 100);

      --  fixup!/squash! subjects naming s1, which --autosquash reorders.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("squashy"), U ("main~2")]);
      Write ("s.txt", "s" & LF);
      Save ("s1 squashy adds s", 110);
      Write ("s.txt", "s2" & LF, Add => True);
      Save ("fixup! s1 squashy adds s", 120);
      Write ("s.txt", "s3" & LF, Add => True);
      Save ("squash! s1 squashy adds s", 130);

      --  Two-level fork for the three-argument --onto form.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("base"), U ("main~2")]);
      Write ("b.txt", "b" & LF);
      Save ("b1 base adds b", 140);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("feature")]);
      Write ("f.txt", "f" & LF);
      Save ("f1 feature adds f", 150);

      Git ([U ("checkout"), U ("-q"), U ("topic")]);

      --  Non-interactive sequence editors. They live inside .git/ rather than in the
      --  working tree on purpose: they must survive every checkout a rebase performs,
      --  which rules out tracking them, and an untracked file in the working tree is
      --  itself something rebase has an opinion about -- one case below probes that
      --  deliberately, and the rest must not be perturbed by it.
      Fixture_Programs.Install (".git/keep", Fixture_Programs.Keep);
      Fixture_Programs.Install (".git/sq", Fixture_Programs.Squash);
      Fixture_Programs.Install (".git/ed", Fixture_Programs.Edit_First);
      Fixture_Programs.Install (".git/drop", Fixture_Programs.Drop_First);
   end Make_Rebase;

   procedure Make_Refs is
   begin
      --  A repo shaped for the refs & branches family: several heads at different
      --  points of history, both tag flavours, remote-tracking refs, a configured
      --  upstream, and a branch whose commit is patch-equivalent to one on main.
      --  Each commit gets its own increasing timestamp so that any date-ordered
      --  output (for-each-ref --sort=committerdate, branch --sort) is a real
      --  ordering rather than a tie-break artifact of the harness's single pinned
      --  date.

      Write ("a.txt", "a" & LF);
      Save ("c1 add a", 10);
      --  Both tag flavours at the same commit: a lightweight tag peels to itself,
      --  an annotated one to a tag object, which for-each-ref/show-ref/describe all
      --  have to distinguish.
      --  Tagger dates are set explicitly too: name-rev and describe rank candidate
      --  tags by tagger date, and leaving every tag on the harness's single pinned
      --  date would turn those cases into a tie-break coin flip rather than a
      --  behaviour worth matching.
      Git ([U ("tag"), U ("light1")]);
      Git ([U ("tag"), U ("-a"), U ("v1.0"), U ("-m"), U ("release one")], Seconds => 11);

      Write ("b.txt", "b" & LF);
      Save ("c2 add b", 20);
      --  An ancestor branch, so `branch --merged` has something to report.
      Git ([U ("branch"), U ("merged-br")]);

      --  A side branch off c1 that is never merged, for --no-merged and for
      --  name-rev/describe having to reach through a non-linear graph.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("topic"), U ("v1.0")]);
      Write ("t.txt", "topic" & LF);
      Save ("c3 topic adds t", 30);

      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c4 main edits a", 40);
      Git ([U ("tag"), U ("-a"), U ("v2.0"), U ("-m"), U ("release two")], Seconds => 41);
      --  A second, strictly newer annotated tag on the same commit, so name-rev and
      --  describe have to choose between two candidates on a defined criterion.
      Git ([U ("tag"), U ("-a"), U ("v2.0-extra"), U ("-m"), U ("release two again")], Seconds => 42);

      --  A branch that is exactly HEAD, so `branch -d` refuses it as merged-but-current
      --  and `describe` on it is an exact match.
      Git ([U ("branch"), U ("feature")]);

      --  A branch carrying a patch-equivalent copy of c2, which is what `cherry`
      --  exists to detect.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("dup"), U ("v1.0")]);
      Git ([U ("cherry-pick"), U ("main~1")], Seconds => 50);
      Write ("own.txt", "own" & LF);
      Save ("c5 dup adds own", 60);
      Git ([U ("checkout"), U ("-q"), U ("main")]);

      --  Remote-tracking refs and a configured upstream, so `branch -r`, `branch -a`,
      --  `branch -vv` and %(upstream) all have input. The remote is a relative path
      --  that is never contacted; it exists only so that git can map refs/heads/main
      --  onto refs/remotes/origin/main via the fetch refspec.
      Git ([U ("remote"), U ("add"), U ("origin"), U ("../origin.git")]);
      --  origin/main deliberately lags one commit behind main, so the ahead/behind
      --  annotation is non-empty.
      Git ([U ("update-ref"), U ("refs/remotes/origin/main"), U ("main~1")]);
      Git ([U ("update-ref"), U ("refs/remotes/origin/topic"), U ("refs/heads/topic")]);
      Git ([U ("symbolic-ref"), U ("refs/remotes/origin/HEAD"), U ("refs/remotes/origin/main")]);
      Git ([U ("config"), U ("branch.main.remote"), U ("origin")]);
      Git ([U ("config"), U ("branch.main.merge"), U ("refs/heads/main")]);
   end Make_Refs;

   procedure Make_Refs2 is
   begin
      --  Refs that live outside refs/heads, refs/tags and refs/remotes. Real
      --  repositories are full of them — refs/notes/*, refs/stash, refs/pull/* from a
      --  fetch refspec, refs/bisect/* — and every ref-enumerating command has to walk
      --  past them without tripping. This is deliberately a separate fixture from
      --  would fail every case in the family and hide everything else.
      Write ("a.txt", "a" & LF);
      Save ("c1 add a");
      Git ([U ("tag"), U ("-a"), U ("v1.0"), U ("-m"), U ("release one")]);
      Write ("b.txt", "b" & LF);
      Save ("c2 add b");
      Git ([U ("branch"), U ("topic"), U ("HEAD~1")]);

      --  Two more branches at HEAD, so `describe --all` at a tagless commit has to
      --  break the tie the way git does: highest priority (all plain branches here),
      --  then the alphabetically smallest full refname -- refs/heads/aaa over main.
      Git ([U ("branch"), U ("aaa")]);
      Git ([U ("branch"), U ("zzz")]);

      Git ([U ("update-ref"), U ("refs/custom/odd"), U ("refs/heads/topic")]);
      Git ([U ("update-ref"), U ("refs/notes/commits"), U ("refs/heads/main")]);
      Git ([U ("update-ref"), U ("refs/pull/7/head"), U ("refs/heads/topic")]);
      Git ([U ("update-ref"), U ("refs/stash"), U ("refs/heads/main")]);
   end Make_Refs2;

   procedure Make_Revlist is
   begin
      --  A history with a merge, a side branch and tags, so traversal order,
      --  --merges/--no-merges, path limiting and ranges all have something to bite
      --  on. Each commit gets its own increasing timestamp: the harness pins one
      --  date for every commit, which would make git's date-ordered traversal a
      --  tie-break artifact rather than a behaviour worth matching.
      Write ("a.txt", "a" & LF);
      Save ("c1 add a", 10);
      Write ("b.txt", "b" & LF);
      Save ("c2 add b", 20);
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "side" & LF);
      Save ("c3 side adds s", 30);
      Write ("s.txt", "more" & LF, Add => True);
      Save ("c4 side edits s", 40);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c5 main edits a", 50);
      Git ([U ("merge"), U ("-q"), U ("--no-ff"), U ("-m"), U ("c6 merge side"), U ("side")], Seconds => 60);
      Write ("a.txt", "a3" & LF, Add => True);
      Save ("c7 main edits a again", 70);
      Git ([U ("tag"), U ("-a"), U ("v2"), U ("-m"), U ("release two")]);
   end Make_Revlist;

   procedure Make_Revparse is
   begin
      Write ("f.txt", "a" & LF);
      Save ("c1");
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("tag"), U ("-a"), U ("v2"), U ("-m"), U ("annotated")]);
      Git ([U ("branch"), U ("feature")]);
      Write ("f.txt", "b" & LF, Add => True);
      Save ("c2");
   end Make_Revparse;

   procedure Make_Rm is
   begin
      --  One file per state check_local_mod distinguishes: unchanged, staged only,
      --  worktree only, and staged content matching neither the file nor HEAD.
      Write ("clean.txt", "base" & LF);
      Write ("staged.txt", "base" & LF);
      Write ("local.txt", "base" & LF);
      Write ("both.txt", "base" & LF);
      D.Create_Path ("sub");
      Write ("sub/nested.txt", "base" & LF);
      Save ("base");
      Write ("staged.txt", "staged" & LF);
      Git ([U ("add"), U ("staged.txt")]);
      Write ("local.txt", "local" & LF);
      Write ("both.txt", "x" & LF);
      Git ([U ("add"), U ("both.txt")]);
      Write ("both.txt", "y" & LF);
   end Make_Rm;

   procedure Make_Rmdir is
   begin
      --  A directory with tracked files under it, plus a nested one, so a literal
      --  pathspec can name a directory at two depths.
      D.Create_Path ("d");
      D.Create_Path ("e/deep");
      Write ("d/f1.txt", "x" & LF);
      Write ("d/f2.txt", "y" & LF);
      Write ("e/deep/g.txt", "q" & LF);
      Write ("top.txt", "z" & LF);
      Save ("base");
   end Make_Rmdir;

   procedure Make_Sparsebr is
   begin
      --  A branchy, directory-shaped repository for `show-branch`, `stage` and
      --  `sparse-checkout`.
      --  Shape:
      --    * three top-level directories (src, docs, tools) plus a nested docs/api,
      --      because a cone-mode sparse-checkout is defined in terms of directories
      --      and a one-directory repository cannot tell "kept" from "everything";
      --    * a file at the root as well, which cone mode always keeps regardless of
      --      what was set, so a tool that drops it is caught;
      --    * three branches forked from three DIFFERENT points of main (alpha from
      --      c1, beta from c2, gamma from c3). show-branch's whole output is the
      --      matrix of which commit is reachable from which head, so branches that
      --      all forked at the same place would make most of the matrix trivial;
      --    * beta and gamma both touch docs/guide.md, so --independent and
      --      --merge-base have a non-degenerate answer;
      --    * a tag on c2, for `show-branch --all`, which lists tags as well as
      --      branches;
      --    * one file left modified-but-unstaged, one deleted-but-not-staged and one
      --      untracked, so `stage` (git's alias for `add`) has all three of the
      --      states -A, -u and a plain pathspec are meant to distinguish.
      --  Commit timestamps are pinned and increasing so the fixture is byte-identical
      --  in the two clones; show-branch prints subjects, not dates, but the commit
      --  ids appear in --sha1-name output.
      D.Create_Path ("src");
      D.Create_Path ("docs/api");
      D.Create_Path ("tools");
      Write ("README.md", "root" & LF);
      Write ("src/one.c", "int one(void);" & LF);
      Write ("src/two.c", "int two(void);" & LF);
      Write ("docs/guide.md", "# guide" & LF);
      Write ("docs/api/ref.md", "# api" & LF);
      Write ("tools/build.dat", "build data" & LF);
      Save ("c1 lay out the tree", 10);
      Write ("src/three.c", "int three(void);" & LF);
      Save ("c2 add src/three", 20);
      Git ([U ("tag"), U ("v1")]);
      Write ("docs/guide.md", "# guide" & LF & "more" & LF);
      Save ("c3 extend the guide", 30);

      --  Forked at c1: knows nothing about src/three.c or the extended guide.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("alpha"), U ("main~2")]);
      Write ("src/four.c", "int four(void);" & LF);
      Save ("a1 alpha adds src/four", 40);

      --  Forked at c2: shares c2 with main but not c3.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("beta"), U ("main~1")]);
      Write ("docs/guide.md", "# guide" & LF & "beta" & LF);
      Save ("b1 beta rewrites the guide", 50);

      --  Forked at the tip, so main is an ancestor of gamma and show-branch has one
      --  head that is strictly ahead of another.
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("gamma"), U ("main")]);
      Write ("docs/guide.md", "# guide" & LF & "more" & LF & "gamma" & LF);
      Save ("g1 gamma extends the guide again", 60);
      Write ("tools/test.dat", "test data" & LF);
      Save ("g2 gamma adds a tool", 70);

      Git ([U ("checkout"), U ("-q"), U ("main")]);

      --  The three working-tree states `stage` has to tell apart.
      Write ("src/one.c", "int one(void);" & LF & "edited" & LF);
      D.Delete_File ("docs/api/ref.md");
      Write ("notes.txt", "scratch" & LF);
   end Make_Sparsebr;

   procedure Make_Status_Tracking is
   begin
      --  The bare remote lives under .git/ so it never shows up as untracked.
      Git ([U ("init"), U ("-q"), U ("--bare"), U (".git/origin.git")]);
      Write ("f.txt", "a" & LF);
      Save ("one");
      Git ([U ("remote"), U ("add"), U ("origin"), U (".git/origin.git")]);
      Git ([U ("push"), U ("-q"), U ("-u"), U ("origin"), U ("main")]);
   end Make_Status_Tracking;

   procedure Make_Status_Ahead is
   begin
      Make_Status_Tracking;
      Write ("f.txt", "b" & LF, Add => True);
      Git ([U ("commit"), U ("-aqm"), U ("two")]);
   end Make_Status_Ahead;

   procedure Make_Status_Behind is
   begin
      Make_Status_Tracking;
      --  Advance the remote by two commits without changing the local branch.
      Git ([U ("clone"), U ("-q"), U ("-b"), U ("main"), U (".git/origin.git"), U (".git/other")]);
      Git ([U ("-C"), U (".git/other"), U ("config"), U ("user.email"), U ("t@e")]);
      Git ([U ("-C"), U (".git/other"), U ("config"), U ("user.name"), U ("T")]);
      Write (".git/other/r1.txt", "r1" & LF);
      Git ([U ("-C"), U (".git/other"), U ("add"), U ("-A")]);
      Git ([U ("-C"), U (".git/other"), U ("commit"), U ("-qm"), U ("remote1")]);
      Write (".git/other/r2.txt", "r2" & LF);
      Git ([U ("-C"), U (".git/other"), U ("add"), U ("-A")]);
      Git ([U ("-C"), U (".git/other"), U ("commit"), U ("-qm"), U ("remote2")]);
      Git ([U ("-C"), U (".git/other"), U ("push"), U ("-q"), U ("origin"), U ("main")]);
      Git ([U ("fetch"), U ("-q"), U ("origin")]);
   end Make_Status_Behind;

   procedure Make_Status_Detached is
   begin
      Write ("f.txt", "a" & LF);
      Save ("one");
      Write ("f.txt", "b" & LF, Add => True);
      Save ("two");
      Git ([U ("checkout"), U ("-q"), U ("--detach"), U ("HEAD~1")]);
      Write ("f.txt", "dirty" & LF, Add => True);
      Write ("u.txt", "unt" & LF);
   end Make_Status_Detached;

   procedure Make_Status_Diverged is
   begin
      Make_Status_Behind;
      Write ("loc.txt", "local" & LF);
      Save ("local");
   end Make_Status_Diverged;

   procedure Make_Status_Initial is
   begin
      Write ("staged.txt", "staged" & LF);
      Write ("untracked.txt", "untracked" & LF);
      Write ("skip.log", "ign" & LF);
      Write (".gitignore", "*.log" & LF);
      Git ([U ("add"), U ("staged.txt"), U (".gitignore")]);
   end Make_Status_Initial;

   procedure Make_Status_Merge is
   begin
      Write ("c.txt", "base" & LF);
      Save ("base");
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("c.txt", "side" & LF);
      Write ("both.txt", "newside" & LF);
      Save ("side");
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("c.txt", "main" & LF);
      Write ("both.txt", "newmain" & LF);
      Save ("main");
      Conflict ([U ("merge"), U ("side")], "c.txt");
   end Make_Status_Merge;

   procedure Make_Subdir is
   begin
      --  need: an ignore rule to query, a staged change to restore, and a file
      --  above the subdirectory to reach back to.
      D.Create_Path ("sub/deep");
      Write (".gitignore", "*.log" & LF);
      Write ("root.txt", "r" & LF);
      Write ("sub/nested.txt", "n" & LF);
      Write ("sub/deep/deeper.txt", "d" & LF);
      Save ("base");
      Write ("root.txt", "changed" & LF);
      Write ("sub/nested.txt", "changed" & LF);
      Git ([U ("add"), U ("sub/nested.txt")]);
      Write ("sub/nested.txt", "again" & LF, Add => True);
      Write ("sub/untracked.txt", "u" & LF);
      Write ("sub/skip.log", "l" & LF);
   end Make_Subdir;

   procedure Make_Tag is
   begin
      Write ("f.txt", "a" & LF);
      Save ("first commit");
      Git ([U ("tag"), U ("light1")]);
      Git ([U ("tag"), U ("-a"), U ("annot1"), U ("-m"), U ("annotated one")]);
      Write ("f.txt", "b" & LF, Add => True);
      Save ("second commit");
      Git ([U ("tag"), U ("light2")]);
      Git ([U ("tag"), U ("-a"), U ("annot2"), U ("-m"), U ("annotated two")]);
      Git ([U ("branch"), U ("feature")]);
   end Make_Tag;

   procedure Make_Transport is
   begin
      --  Every remote lives under .git/ so it never shows up as untracked worktree
      --  state, and every path used by a case is relative to the worktree root, so
      --  the harness can canonicalise the two fixture roots to the same token.
      Git ([U ("init"), U ("-q"), U ("--bare"), U (".git/origin.git")]);
      Git ([U ("init"), U ("-q"), U ("--bare"), U (".git/empty.git")]);

      Write ("f.txt", "a" & LF);
      Save ("one");
      Git ([U ("tag"), U ("v0")]);
      Write ("f.txt", "b" & LF, Add => True);
      Git ([U ("commit"), U ("-aqm"), U ("two")]);
      Git ([U ("branch"), U ("side")]);
      Git ([U ("tag"), U ("-a"), U ("v1"), U ("-m"), U ("release one")]);

      Git ([U ("remote"), U ("add"), U ("origin"), U (".git/origin.git")]);
      Git ([U ("push"), U ("-q"), U ("origin"), U ("main"), U ("side"), U ("--tags")]);
      --  The bare remotes were created with the built-in default branch name, which is
      --  not `main`; point their HEAD at a branch that exists so they advertise HEAD
      --  and so clone has a default branch to check out.
      Git ([U ("--git-dir=.git/origin.git"), U ("symbolic-ref"), U ("HEAD"), U ("refs/heads/main")]);
      Git ([U ("--git-dir=.git/empty.git"), U ("symbolic-ref"), U ("HEAD"), U ("refs/heads/main")]);

      --  A bundle written by git, so the bundle reader is exercised against a file it
      --  did not produce itself.
      Git ([U ("bundle"), U ("create"), U ("-q"), U (".git/all.bundle"), U ("--all")]);

      --  Rewind the local repo one commit and drop everything the remote has, so
      --  fetch/pull/ls-remote all have real work to do and a real gap to report.
      Git ([U ("reset"), U ("-q"), U ("--hard"), U ("HEAD~1")]);
      Git ([U ("tag"), U ("-d"), U ("v0"), U ("v1")]);
      Git ([U ("branch"), U ("-D"), U ("side")]);
      Git ([U ("update-ref"), U ("-d"), U ("refs/remotes/origin/main")]);
      Git ([U ("update-ref"), U ("-d"), U ("refs/remotes/origin/side")]);
      Git ([U ("config"), U ("branch.main.remote"), U ("origin")]);
      Git ([U ("config"), U ("branch.main.merge"), U ("refs/heads/main")]);

      --  A branch and a tag the remote has never seen, so push has something it can
      --  legitimately create; main itself is behind the remote, so pushing it must be
      --  rejected as a non-fast-forward.
      Git ([U ("branch"), U ("topic")]);
      Git ([U ("checkout"), U ("-q"), U ("topic")]);
      Write ("t.txt", "local" & LF);
      Save ("topic");
      Git ([U ("tag"), U ("vlocal")]);
      Git ([U ("checkout"), U ("-q"), U ("main")]);

      --  A second remote name for the `remote` subcommands, and a dangling one that
      --  points at a path that does not exist.
      Git ([U ("remote"), U ("add"), U ("mirror"), U (".git/origin.git")]);
      Git ([U ("remote"), U ("add"), U ("gone"), U (".git/missing.git")]);

      --  One remote-tracking ref under `mirror`, so renaming or removing that remote
      --  has refs to migrate or delete, not just config lines. It is written directly
      --  rather than fetched so that `origin` stays untouched.
      Git ([U ("update-ref"), U ("refs/remotes/mirror/main"), U ("HEAD")]);
   end Make_Transport;

   procedure Make_Wtmutate is
   begin
      --  A clean worktree with a linear history, a side branch that touches a
      --  different file, tags, nested directories and one pre-existing note. Every
      --  working-tree mutation therefore has a well-defined "nothing to preserve"
      --  baseline: any refusal here is a refusal on principle, not on dirty state.
      --  Each commit gets its own increasing timestamp so revision ordering is not a
      --  tie-break artifact of the harness's single pinned date.
      D.Create_Path ("dir");
      D.Create_Path ("sub/deep");
      Write ("a.txt", "a" & LF);
      Write ("dir/b.txt", "b" & LF);
      Write ("sub/deep/d.txt", "d" & LF);
      Save ("c1 add files", 10);
      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c2 edit a", 20);
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "side" & LF);
      Save ("c3 side adds s", 30);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a3" & LF, Add => True);
      Save ("c4 edit a again", 40);
      Git ([U ("notes"), U ("add"), U ("-m"), U ("note on head"), U ("HEAD")], Seconds => 50);

      Git ([U ("config"), U ("core.editor"), U ("true")]);
   end Make_Wtmutate;

   procedure Make_Wtmutate2 is
   begin
      --  modified only in the working tree, one modified only in the index, one
      --  modified in both (so the staged content matches neither HEAD nor the file),
      --  and one untracked. This is the state that decides whether a mutation is
      --  recoverable, so it is where a refusal has to happen and where a command that
      --  proceeds anyway destroys something the object store cannot give back.
      D.Create_Path ("dir");
      Write ("local.txt", "base" & LF);
      Write ("staged.txt", "base" & LF);
      Write ("both.txt", "base" & LF);
      Write ("clean.txt", "base" & LF);
      Write ("dir/b.txt", "b" & LF);
      Save ("c1 add files", 10);
      Write ("a.txt", "a" & LF);
      Save ("c2 add a", 20);
      Git ([U ("tag"), U ("v1")]);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("side")]);
      Write ("s.txt", "side" & LF);
      Save ("c3 side adds s", 30);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "a2" & LF, Add => True);
      Save ("c4 edit a", 40);
      Write ("local.txt", "local" & LF);
      Write ("staged.txt", "staged" & LF);
      Git ([U ("add"), U ("staged.txt")]);
      Write ("both.txt", "x" & LF);
      Git ([U ("add"), U ("both.txt")]);
      Write ("both.txt", "y" & LF);
      Write ("untracked.txt", "untracked" & LF);
      Git ([U ("config"), U ("core.editor"), U ("true")]);
   end Make_Wtmutate2;

   procedure Make_Wtmutate3 is
   begin
      --  A repository left paused in the middle of a conflicted cherry-pick, set up
      --  by real git. Everything after this point is an interoperability test: the
      --  sequencer state on disk is git's (CHERRY_PICK_HEAD, MERGE_MSG, .git/sequencer,
      --  stage 1/2/3 index entries), so --continue/--abort/--skip and any other
      --  mutation has to read a state it did not write itself. A tool that keeps its
      --  own private pause marker will silently disagree here.
      Write ("a.txt", "one" & LF);
      Write ("keep.txt", "keep" & LF);
      Save ("c1 base", 10);
      Git ([U ("checkout"), U ("-q"), U ("-b"), U ("other")]);
      Write ("a.txt", "other" & LF);
      Save ("c2 other edits a", 20);
      Git ([U ("checkout"), U ("-q"), U ("main")]);
      Write ("a.txt", "main" & LF);
      Save ("c3 main edits a", 30);
      Git ([U ("config"), U ("core.editor"), U ("true")]);
      Conflict ([U ("cherry-pick"), U ("other")], "a.txt");
   end Make_Wtmutate3;

begin
   Git ([U ("init"), U ("-q"), U ("-b"), U ("main"), U (".")]);
   Git ([U ("config"), U ("user.email"), U ("t@e")]);
   Git ([U ("config"), U ("user.name"), U ("T")]);
   if Name = "auxcmd" then
      Make_Auxcmd;
   elsif Name = "basic" then
      Make_Basic;
   elsif Name = "blame" then
      Make_Blame;
   elsif Name = "configtext" then
      Make_Configtext;
   elsif Name = "diffplumb" then
      Make_Diffplumb;
   elsif Name = "diffplumb2" then
      Make_Diffplumb2;
   elsif Name = "grepclean" then
      Make_Grepclean;
   elsif Name = "histinspect" then
      Make_Histinspect;
   elsif Name = "histinspect2" then
      Make_Histinspect2;
   elsif Name = "histtools" then
      Make_Histtools;
   elsif Name = "histtools2" then
      Make_Histtools2;
   elsif Name = "histtools3" then
      Make_Histtools3;
   elsif Name = "impexp" then
      Make_Impexp;
   elsif Name = "impexp2" then
      Make_Impexp2;
   elsif Name = "logmsg" then
      Make_Logmsg;
   elsif Name = "maint" then
      Make_Maint;
   elsif Name = "maint2" then
      Make_Maint2;
   elsif Name = "merge" then
      Make_Merge;
   elsif Name = "mergeback" then
      Make_Mergeback;
   elsif Name = "mergeback2" then
      Make_Mergeback2;
   elsif Name = "mergeconflict" then
      Make_Mergeconflict;
   elsif Name = "multirepo" then
      Make_Multirepo;
   elsif Name = "multirepo2" then
      Make_Multirepo2;
   elsif Name = "multirepo3" then
      Make_Multirepo3;
   elsif Name = "output" then
      Make_Output;
   elsif Name = "pathmode" then
      Make_Pathmode;
   elsif Name = "plumbing" then
      Make_Plumbing;
   elsif Name = "prefix" then
      Make_Prefix;
   elsif Name = "rebase" then
      Make_Rebase;
   elsif Name = "refs" then
      Make_Refs;
   elsif Name = "refs2" then
      Make_Refs2;
   elsif Name = "revlist" then
      Make_Revlist;
   elsif Name = "revparse" then
      Make_Revparse;
   elsif Name = "rm" then
      Make_Rm;
   elsif Name = "rmdir" then
      Make_Rmdir;
   elsif Name = "sparsebr" then
      Make_Sparsebr;
   elsif Name = "status-ahead" then
      Make_Status_Ahead;
   elsif Name = "status-behind" then
      Make_Status_Behind;
   elsif Name = "status-detached" then
      Make_Status_Detached;
   elsif Name = "status-diverged" then
      Make_Status_Diverged;
   elsif Name = "status-initial" then
      Make_Status_Initial;
   elsif Name = "status-merge" then
      Make_Status_Merge;
   elsif Name = "status-tracking" then
      Make_Status_Tracking;
   elsif Name = "subdir" then
      Make_Subdir;
   elsif Name = "tag" then
      Make_Tag;
   elsif Name = "transport" then
      Make_Transport;
   elsif Name = "wtmutate" then
      Make_Wtmutate;
   elsif Name = "wtmutate2" then
      Make_Wtmutate2;
   elsif Name = "wtmutate3" then
      Make_Wtmutate3;
   else
      raise Constraint_Error with "unknown parity fixture " & Name;
   end if;
end Prepare_Fixture;
