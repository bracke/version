package Fixture_Programs is
   type Action is
     (Reject, Mark, Block, Delayed, Message, Head, Worktree, Output, Environment, Checkout, Push, Merge,
      Diff_Tool, Diff_Values, Config_Hook, Print_Hook, Probe, Keep, Squash, Edit_First, Drop_First, File_Hook,
      Error_Hook, Credential, Notes_Editor, Tag_Editor, Description_Editor, Bisect, Merge_Driver, Change_Message,
      Template_Editor, Uppercase, Submodule_Path, Submodule_Environment);
   function Tool return String;
   --  Put the fixture program at Path, to do Job with Data.
   --  @param Path Where it goes, as a command names it.
   --  @param Job What it does.
   --  @param Data What it does it with.
   --  @param For_Git Whether git starts it: on Windows it finds a program
   --  only under a name ending in .exe, which Path is given there.
   procedure Install (Path : String; Job : Action; Data : String := ""; For_Git : Boolean := True);
   procedure Run;
end Fixture_Programs;
