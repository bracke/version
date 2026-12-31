package Fixture_Programs is
   type Action is
     (Reject, Mark, Block, Delayed, Message, Head, Worktree, Output, Environment, Checkout, Push, Merge,
      Diff_Tool, Diff_Values, Config_Hook, Print_Hook, Probe, Keep, Squash, Edit_First, Drop_First, File_Hook,
      Error_Hook, Credential, Notes_Editor, Tag_Editor, Description_Editor, Bisect, Merge_Driver, Change_Message,
      Template_Editor, Uppercase, Submodule_Path, Submodule_Environment);
   function Tool return String;
   procedure Install (Path : String; Job : Action; Data : String := "");
   procedure Run;
end Fixture_Programs;
