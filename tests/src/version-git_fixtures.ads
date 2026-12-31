package Version.Git_Fixtures is

   function Capture
     (Dir, Command : String; Input : String := ""; Merge : Boolean := False;
      Expect_Failure : Boolean := False; Errors : Boolean := False; Status : Integer := -1) return String;
   procedure Compare (Dir, CLI, Args : String; Input : String := "");
   procedure Run (Dir : String; Command : String; Expect_Failure : Boolean := False; Input : String := "");

   procedure Init_Repo_With_One_Commit
     (Root : String);

   procedure Init_Repo_With_Similar_Files
      (Root : String);

end Version.Git_Fixtures;