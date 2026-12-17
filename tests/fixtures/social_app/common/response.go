package common

import "github.com/gin-gonic/gin"

type ErrorResponse struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func BadRequest(c *gin.Context, err error) {
	c.JSON(400, ErrorResponse{Code: 400, Message: err.Error()})
}
