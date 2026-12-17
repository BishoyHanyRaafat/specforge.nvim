package handlers

import (
	"net/http"

	"github.com/example/social-app/common"
	"github.com/gin-gonic/gin"
)

type PostHandler struct{}

type CreatePostRequest struct {
	Title string `json:"title" binding:"required"`
	Body  string `json:"body" binding:"required"`
}

type PostResponse struct {
	ID    string `json:"id"`
	Title string `json:"title"`
	Body  string `json:"body"`
}

func (h *PostHandler) CreatePost(c *gin.Context) {
	var req CreatePostRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		common.BadRequest(c, err)
		return
	}

	resp := PostResponse{
		ID:    "1",
		Title: req.Title,
		Body:  req.Body,
	}
	c.JSON(http.StatusCreated, resp)
}

func (h *PostHandler) GetPost(c *gin.Context) {
	id := c.Param("id")
	includeComments := c.DefaultQuery("include_comments", "false")
	_ = includeComments

	c.JSON(http.StatusOK, PostResponse{ID: id})
}

// DeletePost godoc
//
// @Summary      Manually written delete summary
// @Description  Soft deletes a post by ID
// @Tags         Posts, Moderation
// @Param        id  path  string  true  "Custom post ID desc"
// @Success      204
// @Router       /api/v1/legacy-posts/{id} [post]
func (h *PostHandler) DeletePost(c *gin.Context) {
	_ = c.Param("id")
	c.Status(http.StatusNoContent)
}
